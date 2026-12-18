--!strict
export type entry_Type = {
	key: string,
	value: {
		Type: number,
		Region: string,
		Rating: number,
		RD: number,
		Volatility: number,
		JoinTime: number,
	},
}

export type rendermap_Type = {
	static: boolean,
	method: (entry: entry_Type) -> any,
}

export type instances_Type = {
	gui: ScreenGui,
	frames: {
		in_queue: Frame,
		match_found: Frame,
		monitoring: {
			menu: Frame,
			search_box: TextBox,
			scrolling_frame: ScrollingFrame,
		},
	},
	buttons: {
		queue: {
			join: GuiButton,
			cancel: GuiButton,
		},
		monitoring: {
			open: GuiButton,
			close: GuiButton,
		},
	},
}

return {}
