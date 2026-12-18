--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)

--//Variables
local Glicko2 = {}
local SCALE = 173.7178
local CONVERGENCE = 0.000001

--//Types
export type rating_Type = {
	Rating: number,
	RD: number,
	Volatility: number,
}
export type result_Type = {
	opponent: rating_Type,
	score: number,
}

--//Functions
local function toGlicko2(rating: number, rd: number): (number, number)
	return (rating - MemoryConfig.Rating.default_rating) / SCALE, rd / SCALE
end

local function fromGlicko2(mu: number, phi: number): (number, number)
	return mu * SCALE + MemoryConfig.Rating.default_rating, phi * SCALE
end

local function g(phi: number): number
	return 1 / math.sqrt(1 + 3 * phi ^ 2 / math.pi ^ 2)
end

local function expected(mu: number, opponentMu: number, opponentPhi: number): number
	return 1 / (1 + math.exp(-g(opponentPhi) * (mu - opponentMu)))
end

local function newVolatility(sigma: number, phi: number, variance: number, delta: number): number
	local tau = MemoryConfig.Rating.tau
	local logSigma = math.log(sigma ^ 2)

	local function f(x: number): number
		local ex = math.exp(x)
		local top = ex * (delta ^ 2 - phi ^ 2 - variance - ex)
		local bottom = 2 * (phi ^ 2 + variance + ex) ^ 2
		return top / bottom - (x - logSigma) / tau ^ 2
	end

	local lower = logSigma
	local upper: number
	if delta ^ 2 > phi ^ 2 + variance then
		upper = math.log(delta ^ 2 - phi ^ 2 - variance)
	else
		local k = 1
		while f(logSigma - k * tau) < 0 do
			k += 1
		end
		upper = logSigma - k * tau
	end

	local fLower, fUpper = f(lower), f(upper)
	while math.abs(upper - lower) > CONVERGENCE do
		local middle = lower + (lower - upper) * fLower / (fUpper - fLower)
		local fMiddle = f(middle)
		if fMiddle * fUpper <= 0 then
			lower, fLower = upper, fUpper
		else
			fLower /= 2
		end
		upper, fUpper = middle, fMiddle
	end

	return math.exp(lower / 2)
end

function Glicko2.update(player: rating_Type, results: { result_Type }): rating_Type
	local mu, phi = toGlicko2(player.Rating, player.RD)
	local sigma = player.Volatility

	if #results == 0 then
		local _, rd = fromGlicko2(mu, math.sqrt(phi ^ 2 + sigma ^ 2))
		return { Rating = player.Rating, RD = math.min(rd, MemoryConfig.Rating.default_rd), Volatility = sigma }
	end

	local varianceInverse = 0
	local scoreSum = 0
	for _, result in pairs(results) do
		local opponentMu, opponentPhi = toGlicko2(result.opponent.Rating, result.opponent.RD)
		local chance = expected(mu, opponentMu, opponentPhi)
		varianceInverse += g(opponentPhi) ^ 2 * chance * (1 - chance)
		scoreSum += g(opponentPhi) * (result.score - chance)
	end
	local variance = 1 / varianceInverse
	local delta = variance * scoreSum

	local newSigma = newVolatility(sigma, phi, variance, delta)
	local phiStar = math.sqrt(phi ^ 2 + newSigma ^ 2)
	local newPhi = 1 / math.sqrt(1 / phiStar ^ 2 + 1 / variance)
	local newMu = mu + newPhi ^ 2 * scoreSum

	local rating, rd = fromGlicko2(newMu, newPhi)
	return { Rating = rating, RD = math.min(rd, MemoryConfig.Rating.default_rd), Volatility = newSigma }
end

function Glicko2.decay(player: rating_Type, periods: number): number
	local _, phi = toGlicko2(player.Rating, player.RD)
	local _, rd = fromGlicko2(0, math.sqrt(phi ^ 2 + periods * player.Volatility ^ 2))
	return math.min(rd, MemoryConfig.Rating.default_rd)
end

function Glicko2.composite(players: { rating_Type }): rating_Type
	local rating, rdSquared, volatility = 0, 0, 0
	for _, player in pairs(players) do
		rating += player.Rating
		rdSquared += player.RD ^ 2
		volatility += player.Volatility
	end
	return {
		Rating = rating / #players,
		RD = math.sqrt(rdSquared / #players),
		Volatility = volatility / #players,
	}
end

function Glicko2.winChance(teamA: { rating_Type }, teamB: { rating_Type }): number
	local a, b = Glicko2.composite(teamA), Glicko2.composite(teamB)
	local muA, phiA = toGlicko2(a.Rating, a.RD)
	local muB, phiB = toGlicko2(b.Rating, b.RD)
	return expected(muA, muB, math.sqrt(phiA ^ 2 + phiB ^ 2))
end

function Glicko2.updateTeams(teamA: { rating_Type }, teamB: { rating_Type }, scoreA: number): ({ rating_Type }, { rating_Type })
	local compositeA, compositeB = Glicko2.composite(teamA), Glicko2.composite(teamB)
	local newA: { rating_Type }, newB: { rating_Type } = {}, {}
	for i, player in pairs(teamA) do
		newA[i] = Glicko2.update(player, { { opponent = compositeB, score = scoreA } })
	end
	for i, player in pairs(teamB) do
		newB[i] = Glicko2.update(player, { { opponent = compositeA, score = 1 - scoreA } })
	end
	return newA, newB
end

return Glicko2
