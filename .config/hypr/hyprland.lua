---@module 'hl'

function launch_app(cmd)
	return hl.dsp.exec_cmd("uwsm-app -s app.slice -- " .. cmd)
end

local function lid_closed()
	local f = io.open("/proc/acpi/button/lid/LID0/state", "r")
	if not f then
		return false
	end
	local state = f:read("*l")
	f:close()
	return state ~= nil and state:match("closed") ~= nil
end

-- Default
hl.monitor({
	output = "",
	mode = "preferred",
	position = "auto",
	scale = 1.25,
})

local function internal_screen(closed, position)
	hl.monitor({
		output = "desc:BOE 0x0BCA",
		mode = "2256x1504@59.99900",
		position = position or "auto",
		scale = 1.33,
		disabled = closed,
	})
end
internal_screen(lid_closed())

-- AOC Monitor
local aoc = "desc:AOC U34G2G4R3 0x00002828"
hl.monitor({
	output = aoc,
	mode = "3440x1440@144",
	position = "auto-right",
	scale = 1.33,
	supports_hdr = -1,
})

-- --- Other Monitors ---

hl.monitor({
	output = "desc:Technical Concepts Ltd Beyond TV 0x00010000",
	mode = "preferred",
	position = "auto-up",
	scale = 2.5,
})

hl.monitor({
	output = "ipad-1",
	mode = "1366x1024@60",
	position = "auto-right",
	scale = 1,
})

-- --- Workspaces ---

for i = 1, 10 do
	if i == 3 then
		hl.workspace_rule({ workspace = "3", monitor = "eDP-1", default = true })
	else
		hl.workspace_rule({ workspace = tostring(i), monitor = aoc, default = i == 1 })
	end
end

hl.workspace_rule({ workspace = "1", layout = "scrolling" })
hl.workspace_rule({ workspace = "2", layout = "scrolling" })

-- Autostart
hl.on("hyprland.start", function()
	if not hl.get_monitor(aoc) then
		hl.dispatch(hl.dsp.focus({ workspace = 1 }))
	end
	hl.exec_cmd("hyprpm reload")
	hl.exec_cmd("uwsm finalize")
	hl.exec_cmd("systemctl --user start xdg-desktop-portal-gnome.service")
	hl.exec_cmd("waypaper --restore")
	hl.exec_cmd(
		"test -e /usr/share/glib-2.0/schemas/zz1-aeases-os-icons.gschema.override && gsettings reset org.gnome.desktop.interface icon-theme"
	) -- reset back to old icon theme to revert Plasma's GTK sync
	-- hl.exec_cmd("linux-wallpaperengine --no-fullscreen-pause --screen-root eDP-1 --screen-root DP-2 2837297807")
	hl.exec_cmd("psst-polkit-agent")
	hl.exec_cmd("psst-keyring-prompter")
	-- hl.exec_cmd("systemctl --user start hypridle.service") -- single instance; bare `hypridle` can stack up
	hl.exec_cmd("noctalia")
	hl.exec_cmd("wl-clip-persist --clipboard regular")
	-- ^^^ fixes borderline retrded behaviour where clipboard information is deleted when app is closed (for 'security', no other os does this btw)
	hl.exec_cmd("kdeconnectd")
	hl.exec_cmd("sleep 4; pactl set-sink-mute 'alsa_output.pci-0000_c1_00.6.analog-stereo-speaker' 1")
	-- Mute laptop speakers on boot
	hl.exec_cmd("fcitx5")
	hl.exec_cmd("keyd-application-mapper -d")
	hl.exec_cmd("$HOME/.local/bin/screenshare-privacy off") -- a share cut off by reboot/logout never ran its "off"
end)

hl.on("window.open", function(w)
	if (w.title or ""):lower() == "picture-in-picture" then
		hl.exec_cmd("qs -n -p $HOME/.local/share/headless-pip/browser-pip.qml")
	end
end)

-- ############ Others #############


-- Clamshell Mode configuration
hl.bind("switch:on:Lid Switch", function()
	if hl.get_monitor(aoc) then
		internal_screen(true)
	end
end, { locked = true })
hl.bind("switch:off:Lid Switch", function()
	internal_screen(false, hl.get_monitor(aoc) and "auto-left" or "auto")
end, { locked = true })

hl.config({
	debug = {
		full_cm_proto = false,
		disable_logs = false,
		enable_stdout_logs = true,
	},

	general = {
		gaps_in = 2,
		gaps_out = 8,
		border_size = 2,
		col = {
			active_border = "rgba(4385BEee)",
			inactive_border = "rgba(100F0Fee)",
		},
		resize_on_border = false,
		no_focus_fallback = false,
		layout = "master",
		allow_tearing = true,
	},
	input = {
		kb_layout = "us",
		follow_mouse = 1,
		-- don't let a window sliding under a stationary cursor steal focus
		-- (scrolling layout shifts the viewport when a new column opens)
		mouse_refocus = true,
		focus_on_close = 1,
		special_fallthrough = false,
		touchpad = {
			natural_scroll = true,
			clickfinger_behavior = false,
			tap_to_click = false,
			-- tap-to-click = 0,
			disable_while_typing = true,
			scroll_factor = 0.3,
		},
		force_no_accel = true,
		sensitivity = -0.8,
		-- -1.0 to 1.0, 0 means no modification.
	},

	animations = {
		enabled = true,
	},

	xwayland = {
		force_zero_scaling = true,
		use_nearest_neighbor = false,
	},

	cursor = {
		sync_gsettings_theme = true,
	},

	scrolling = {
		fullscreen_on_one_column = false,
		column_width = 0.5,
		focus_fit_method = 1,
		follow_focus = true,
		follow_min_visible = 1.0, -- focus never scrolls
		explicit_column_widths = "0.5, 0.667, 0.8, 1.0",
	},

	decoration = {
		rounding = 10,
		-- screen_shader = /home/zane/.config/hypr/shader.frag
		blur = {
			enabled = true,
			xray = false,
			special = false,
			new_optimizations = true,
			size = 3,
			passes = 3,
			brightness = 2,
			noise = 0.01,
			contrast = 1,
			popups = false,
			popups_ignorealpha = 0.6,
		},
		shadow = {
			enabled = true,
			range = 20,
			offset = "0 2",
			render_power = 4,
			color = "rgba(00000028)",
			color_inactive = "rgba(00000012)",
		},
	},

	master = {
		new_on_top = true,
		-- new_status = master
		mfact = 0.50,
	},

	dwindle = {
		-- See https://wiki.hyprland.org/Configuring/Dwindle-Layout/ for more
		preserve_split = true,
		-- you probably want this
		smart_resizing = true,
	},

	group = {
		insert_after_current = true,
		focus_removed_window = true,
		-- same as general borders, so a grouped window doesn't stand out
		col = {
			border_active = "rgba(4385BEee)",
			border_inactive = "rgba(100F0Fee)",
			border_locked_active = "rgba(D77757ee)",
			border_locked_inactive = "rgba(100F0Fee)",
		},
		groupbar = {
			enabled = true,
			gradients = true,
			render_titles = true,
			height = 24,
			text_offset = 1,
			gradient_rounding = 8,
			gradient_rounding_power = 2.0,
			-- every tab its own pill, not one bar with rounded ends
			round_only_edges = false,
			gradient_round_only_edges = false,
			indicator_height = 0,
			indicator_gap = 0,
			keep_upper_gap = true,
			priority = 1,
			font_size = 13,
			font_family = "Adwaita Sans",
			gaps_in = 4,
			gaps_out = 6,
			text_color = "rgba(ECEFF4ff)",
			text_color_inactive = "rgba(ECEFF499)",
			col = {
				active = "rgba(4385BEcc)",
				inactive = "rgba(1E1D1Dcc)",
				locked_active = "rgba(D77757cc)",
				locked_inactive = "rgba(1E1D1Dcc)",
			},
			blur = true,
		},
	},

	binds = {
		hide_special_on_workspace_change = true,
	},

	misc = {
		-- See https://wiki.hyprland.org/Configuring/Variables/ for more
		initial_workspace_tracking = 1,
		middle_click_paste = false,
		enable_anr_dialog = false, -- dont tell me when apps not responding i can tell
		render_unfocused_fps = 60, -- browser PiP video (window_rules.lua) is drawn at this rate while hidden
		font_family = "Minecraft",
		enable_swallow = true,
		-- swallow_regex = "kitty|kitty-spawn",
		-- swallow_regex = "org.gnome.Nautilus",
		session_lock_xray = true,
		key_press_enables_dpms = true,
		mouse_move_enables_dpms = true, -- wake from `noscreen` / idle screen-off on mouse move
		allow_session_lock_restore = true,
		background_color = "0x100F0F",
		disable_hyprland_logo = true,
		disable_splash_rendering = true,
	},
})

hl.curve("emphasizedDecel", { type = "bezier", points = { { 0.05, 0.7 }, { 0.1, 1 } } })
hl.curve("overshot", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.1 } } })
hl.curve("emphasizedAccel", { type = "bezier", points = { { 0.03, 0 }, { 0.8, 0.15 } } })
hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
hl.curve("easeInOutCubic", { type = "bezier", points = { { 0.65, 0.05 }, { 0.36, 1 } } })
hl.curve("macSmooth", { type = "bezier", points = { { 0.25, 0.1 }, { 0.25, 1 } } })
-- niri's workspace-switch spring: stiffness 1000, damping-ratio 1.0 (critically damped)
-- damping = 2 * ratio * sqrt(stiffness * mass)
hl.curve("niriWorkspace", { type = "spring", mass = 1, stiffness = 1000, damping = 2 * math.sqrt(1000) })

hl.animation({ leaf = "windowsIn", enabled = true, speed = 3, bezier = "default", style = "slide" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 2, bezier = "emphasizedDecel", style = "popin 90%" })
hl.animation({ leaf = "windowsMove", enabled = true, speed = 2, bezier = "emphasizedDecel", style = "slide" })
hl.animation({ leaf = "border", enabled = true, speed = 2, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 1, bezier = "emphasizedDecel" })
hl.animation({ leaf = "fade", enabled = true, speed = 3, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 5, spring = "niriWorkspace", style = "slidevert" })
hl.animation({ leaf = "layers", enabled = true, speed = 5, bezier = "default" })
hl.animation({ leaf = "specialWorkspaceIn", enabled = true, speed = 3, bezier = "easeOutQuint", style = "slide top" })
hl.animation({
	leaf = "specialWorkspaceOut",
	enabled = true,
	speed = 2,
	bezier = "easeInOutCubic",
	style = "slide bottom",
})

hl.gesture({
	fingers = 4,
	direction = "horizontal",
	action = "workspace",
})

hl.gesture({
	fingers = 3,
	direction = "horizontal",
	scale = 8,
	action = "scroll_move",
})

hl.gesture({
	fingers = 3,
	direction = "down",
	scale = 3.5,
	action = "special",
	workspace_name = "scratchpad",
})

hl.config({
	gestures = {
		-- See https://wiki.hyprland.org/Configuring/Variables/ for more
		workspace_swipe_distance = 22,
		-- workspace_swipe_cancel_ratio = 0,
		workspace_swipe_min_speed_to_force = 10,
		-- workspace_swipe_forever = true

		scrolling = {
			move_snap_to_grid = false,
			move_snap_cursor = true,
		},
	},
})

require("keys")
require("window_rules")
require("screenshare") -- after window_rules: its border/reveal rules must win
require("dropdown")
require("hyprbars")
