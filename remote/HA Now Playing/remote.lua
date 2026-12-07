-- HA Now Playing: shows what Windows is playing and sends real play/pause to it.
-- nowplaying.ps1 runs in the background, reads Windows' media sessions and writes them to a JSON file;
-- this script shows that in the labels (the Home Assistant integration reads the np_* labels) and hands
-- commands to the helper through a second file. Without the helper, the buttons fall back to media keys.

local fs = libs.fs;
local data = libs.data;
local keyboard = libs.keyboard;
local timer = libs.timer;

local tmp = (os.getenv and os.getenv("TEMP")) or fs.expand("%TEMP%");
local state_file = fs.combine(tmp, "ha-nowplaying-state.json");
local command_file = fs.combine(tmp, "ha-nowplaying-commands.txt");
local beat_file = fs.combine(tmp, "ha-nowplaying-heartbeat.txt");
local helper = fs.combine(fs.remotedir(), "nowplaying.ps1");

local tid = nil;
local state = {};
local last_seq = nil;
local stale = 99;       -- ticks since the helper last wrote
local restart_wait = 0; -- ticks before trying to start the helper again
local shown = {};       -- what each label shows, so only changes are sent

local function quote(path)
	return "'" .. string.gsub(path, "'", "''") .. "'";
end

-- UTF-8 text as a list of UTF-16LE bytes, which is what -EncodedCommand takes
local function utf16le(s)
	local out = {};
	local i = 1;
	while i <= #s do
		local c = s:byte(i);
		local cp;
		if c < 0x80 then
			cp = c; i = i + 1;
		elseif c < 0xE0 then
			cp = (c % 0x20) * 0x40 + s:byte(i + 1) % 0x40; i = i + 2;
		elseif c < 0xF0 then
			cp = (c % 0x10) * 0x1000 + (s:byte(i + 1) % 0x40) * 0x40 + s:byte(i + 2) % 0x40; i = i + 3;
		else
			cp = (c % 0x08) * 0x40000 + (s:byte(i + 1) % 0x40) * 0x1000 + (s:byte(i + 2) % 0x40) * 0x40
				+ s:byte(i + 3) % 0x40; i = i + 4;
		end
		local units = { cp };
		if cp >= 0x10000 then
			cp = cp - 0x10000;
			units = { 0xD800 + math.floor(cp / 0x400), 0xDC00 + cp % 0x400 };
		end
		for _, u in ipairs(units) do
			out[#out + 1] = u % 256;
			out[#out + 1] = math.floor(u / 256);
		end
	end
	return out;
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

local function base64(bytes)
	local out = {};
	for i = 1, #bytes, 3 do
		local a, b, c = bytes[i], bytes[i + 1], bytes[i + 2];
		local n = a * 65536 + (b or 0) * 256 + (c or 0);
		local d = { math.floor(n / 262144) % 64, math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64 };
		out[#out + 1] = B64:sub(d[1] + 1, d[1] + 1) .. B64:sub(d[2] + 1, d[2] + 1)
			.. (b and B64:sub(d[3] + 1, d[3] + 1) or "=") .. (c and B64:sub(d[4] + 1, d[4] + 1) or "=");
	end
	return table.concat(out);
end

local attempts = 0;

local function start_helper()
	attempts = attempts + 1;
	local ok, err;
	if attempts % 2 == 1 then
		-- launch.vbs runs the helper with no window at all
		ok, err = pcall(os.open, fs.combine(fs.remotedir(), "launch.vbs"));
	else
		-- Windows Script Host can be turned off; then cmd's start, which flashes a window.
		-- (From the server, os.start never runs powershell and script.batch waits for it to exit.)
		-- The command goes base64-encoded so no quoting (the folder name has spaces) can break it.
		local command = "& " .. quote(helper) .. " " .. quote(state_file) .. " " .. quote(command_file)
			.. " " .. quote(beat_file);
		ok, err = pcall(os.execute, 'start "" /min powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden'
			.. ' -ExecutionPolicy Bypass -EncodedCommand ' .. base64(utf16le(command)));
	end
	if not ok then
		print("HA Now Playing: couldn't start the helper: " .. tostring(err));
	end
end

local function show(id, text)
	text = text or "";
	if shown[id] ~= text then
		shown[id] = text;
		layout[id].text = text;
	end
end

local function clock(seconds)
	seconds = math.floor(tonumber(seconds) or 0);
	local h = math.floor(seconds / 3600);
	local m = math.floor((seconds % 3600) / 60);
	local s = seconds % 60;
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s);
	end
	return string.format("%d:%02d", m, s);
end

-- start the helper unless a start is already under way (a second copy exits at once anyway)
local function ensure_helper()
	if restart_wait <= 0 then
		start_helper();
		restart_wait = 10;
	end
end

local function tick()
	pcall(fs.write, beat_file, "1");

	local ok, s = pcall(function() return data.fromjson(fs.read(state_file)); end);
	if ok and type(s) == "table" and s.seq ~= nil and s.seq ~= last_seq then
		-- the first read may be a file a stopped helper left behind: only a change proves it's running
		if last_seq ~= nil then
			state = s;
			stale = 0;
		end
		last_seq = s.seq;
	else
		stale = stale + 1;
	end

	-- the helper writes every second
	if stale >= 2 then
		ensure_helper();
	end
	restart_wait = restart_wait - 1;

	if stale >= 5 then
		state = {};
		show("np_state", "Helper not running");
	else
		show("np_state", state.status);
	end
	show("np_title", state.title);
	show("np_artist", state.artist);
	show("np_app", state.app);
	local duration = tonumber(state.duration) or 0;
	if duration > 0 then
		show("np_time", clock(state.position) .. " / " .. clock(duration));
	else
		show("np_time", "");
	end
end

local media_keys = {
	play = "mediaplaypause", pause = "mediaplaypause", play_pause = "mediaplaypause",
	next = "medianext", previous = "mediaprevious", stop = "mediastop",
};

local function media(command)
	-- VLC found by its window title has no session to command: media keys are all there is
	-- (for play and pause that's a toggle). Same when the helper can't be started at all.
	if state.source == "window" or (stale >= 15 and attempts >= 2) then
		keyboard.press(media_keys[command]);
		return;
	end
	-- Everything else goes to the helper, never a blind toggle: a toggle turns "pause" into "play"
	-- when the state is out of date. A helper that isn't running is started and picks the command up.
	if fs.exists(command_file) then
		fs.append(command_file, command .. "\n");
	else
		fs.write(command_file, command .. "\n");
	end
	if stale >= 2 then
		ensure_helper();
	end
end

events.create = function()
	tick();
	tid = timer.interval(tick, 1000);
end

events.focus = function()
	-- a client (re)opened the remote: send it every label again
	shown = {};
	tick();
end

events.destroy = function()
	if tid ~= nil then
		timer.cancel(tid);
		tid = nil;
	end
end

--@help Play (does nothing if already playing)
actions.play = function() media("play"); end

--@help Pause (does nothing if already paused)
actions.pause = function() media("pause"); end

--@help Toggle play/pause
actions.play_pause = function() media("play_pause"); end

--@help Next track
actions.next = function() media("next"); end

--@help Previous track
actions.previous = function() media("previous"); end

--@help Stop playback
actions.stop = function() media("stop"); end

--@help Raise system volume
actions.volume_up = function() keyboard.press("volumeup"); end

--@help Lower system volume
actions.volume_down = function() keyboard.press("volumedown"); end

--@help Mute or unmute system volume
actions.volume_mute = function() keyboard.press("volumemute"); end
