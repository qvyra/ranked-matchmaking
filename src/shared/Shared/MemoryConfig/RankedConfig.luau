--!strict
return {
	Queue = {
		timeouts = {
			default = 120,
			rating_only = 90,
			non_region = 60,
		},
		window = {
			base = 100,
			rd_factor = 1.5,
			volatility_factor = 200,
			wait_step = 30,
			wait_growth = 50,
			max = 800,
		},
		match_types = { 1, 2, 3 },
		max_win_chance = 0.7,
		default_region = "EU",
		lock_time = 5,
		max_retries = 3,
	},
	Matchmaking = {
		teleport_enabled = true,
		teleport_place_id = 97711992389250,
		teleport_delay = 10,
		timeout = 60,
		max_retries = 3,
	},
	Rating = {
		default_rating = 1500,
		default_rd = 350,
		default_volatility = 0.06,
		tau = 0.5,
		period_length = 604800,
	},
}
