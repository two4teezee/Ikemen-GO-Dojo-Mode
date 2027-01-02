-- IKEMEN GO DOJO MODULE --------------------------------------------------
---------------------------------------------------------------------------
-- Module developed by two4teezee
--
-- The Ikemen GO Dojo Module is the evolution of the Ikemen GO Trials Mode,
-- enabling four game modes on a shared core:
--   - Trials - per-character combo trials
--   - System Tutorial - game-wide lessons
--   - Character Guides - per-character lessons
--   - Combined Tutorial - system lessons + character guides in one mode
--
-- It features full screenpack integration via config.ini, +system.def, and
-- dojo.def. Documentation on writing trials and lessons, and on configuring 
-- each mode, is in the Wiki; README.md covers getting started. See the Wiki
-- pages on the Ikemen GO Dojo Module GitHub repository, which are kept up to
-- date with the latest features. The Dojo is a massive module with many 
-- features, and they are all covered in the Wiki.
---------------------------------------------------------------------------

-- Sections follow the lifecycle; only Startup runs at load; dojo.f_matchLoop is one match frame.
-- State per session: dojo.ini, t_profiles, t_tracks, systemLessons, chapterNames, chars' lessons.
-- State per profile (p): ui, opts, progress, anchored, vislcx, pause nodes; in force: dojo.profile/ui.
-- State per mode entry: track, demoOnly, Game Tutorial cast (playerRef, dummyRef, gameP1/P2/Stage).
-- State per select screen: pendingLesson, backToSelect, backToSelectSnap, selectScreenPalMod.
-- State per match: data (from first fight frame), draw, select, selectFilter/Header/Dirty, p1selref.
-- State while running: pages, demo, shield, rec, scripts[1] (demo), scripts[2] (dummy).

--;===========================================================
--; Configuration Files
--;===========================================================
local modulePath = "external/mods/dojo/"

-- Warn about the old trials/tutorial modules, which clash with the Dojo.
for _, old in ipairs({'external/mods/trials/trials.lua', 'external/mods/tutorial/tutorial.lua'}) do
	if main.f_fileExists(old) then
		print('Dojo: ' .. old .. ' is still installed; remove its folder, the Dojo replaces it.')
	end
end

local zss = gameOption("Common.States")
table.insert(zss, modulePath .. "dojo.zss")
modifyGameOption("Common.States", zss)

dojo = {}

dojo.configPath = modulePath .. 'config.ini'

local cfgok, cfg = pcall(loadIni, dojo.configPath, false)
if not cfgok then
	print('Dojo: cannot read ' .. dojo.configPath .. '. Player preferences will not persist.')
end
dojo.ini = cfgok and cfg or {}
if type(dojo.ini.Options) ~= 'table' then dojo.ini.Options = {} end
if type(dojo.ini.Config) ~= 'table' then dojo.ini.Config = {} end
if type(dojo.ini.Modes) ~= 'table' then dojo.ini.Modes = {} end
if type(dojo.ini.Gating) ~= 'table' then dojo.ini.Gating = {} end

-- Read a true/false setting (true/yes/1/on, false/no/0/off); anything else gives default.
local function f_bool(v, default)
	if type(v) == 'boolean' then
		return v
	end
	local s = tostring(v or ''):lower():match('^%s*(.-)%s*$')
	if s == 'true' or s == 'yes' or s == '1' or s == 'on' then
		return true
	elseif s == 'false' or s == 'no' or s == '0' or s == 'off' then
		return false
	end
	return default
end

local function f_cfgPath(key)
	local v = dojo.ini.Config[key]
	if type(v) ~= 'string' then
		return ''
	end
	return (v:gsub('\\', '/'):match('^%s*(.-)%s*$'))
end

--;===========================================================
--; Profiles, tracks and mode switches
--;===========================================================
-- A profile sets a mode family apart: game mode, def sections, options, save file, char key.
dojo.t_profiles = {
	trials = {
		id = 'trials',
		label = 'Trials',
		gamemode = 'trials',
		title = 'trials',
		uiSections = {'dojo', 'trials_mode'},
		optsKey = 'Trials',
		timerKey = 'TrialTimer',
		progressPath = 'save/trials.json',
		bucket = 'trials',
		pauseSection = 'trials_pause_menu',
		charKey = 'trials',
		dataField = 'trialsdata',
		dummyKey = 'TrialsDummy',
		stageKey = 'TrialsStage',
		system = false,
	},
	tutorial = {
		id = 'tutorial',
		label = 'Tutorial',
		gamemode = 'tutorial',
		title = 'tutorial',
		uiSections = {'dojo', 'tutorial_mode'},
		optsKey = 'Tutorial',
		timerKey = 'LessonTimer',
		progressPath = 'save/tutorial.json',
		bucket = 'lessons',
		pauseSection = 'tutorial_pause_menu',
		charKey = 'tutorial',
		dataField = 'tutorialdata',
		dummyKey = 'TutorialDummy',
		playerKey = 'TutorialPlayerChar',
		stageKey = 'TutorialStage',
		system = true,
	},
}
-- Fixed order, so load-time builds and messages are stable.
dojo.t_profileOrder = {'trials', 'tutorial'}

-- Tracks: key is the [Modes] switch, legacy the old Tutorial Mode itemname.
dojo.t_tracks = {
	trials   = {profile = 'trials',   itemname = 'trials',           key = 'Trials'},
	game     = {profile = 'tutorial', itemname = 'systemtutorial',   key = 'SystemTutorial',   legacy = 'tutorialgame'},
	chars    = {profile = 'tutorial', itemname = 'characterguides',  key = 'CharacterGuides',  legacy = 'tutorialchars'},
	combined = {profile = 'tutorial', itemname = 'combinedtutorial', key = 'CombinedTutorial', legacy = 'tutorial'},
}

-- [Modes] switch: off disables a track; anything else, or absent, enables it.
for _, t in pairs(dojo.t_tracks) do
	t.enabled = f_bool(dojo.ini.Modes[t.key], true)
	if t.enabled then
		dojo.t_profiles[t.profile].enabled = true
	end
end

for _, p in pairs(dojo.t_profiles) do
	if type(dojo.ini.Options[p.optsKey]) ~= 'table' then dojo.ini.Options[p.optsKey] = {} end
	p.opts = dojo.ini.Options[p.optsKey]
	-- [Config] dummy / stage / P1 overrides; blank means picked on the select screen.
	p.dummyPath = f_cfgPath(p.dummyKey)
	p.stagePath = f_cfgPath(p.stageKey)
	p.playerCharPath = p.playerKey ~= nil and f_cfgPath(p.playerKey) or ''
end
-- Accept the pre-rename keys TrialsChar / TutorialChar.
for _, r in ipairs({{'trials', 'TrialsChar'}, {'tutorial', 'TutorialChar'}}) do
	local p, old = dojo.t_profiles[r[1]], r[2]
	if p.dummyPath == '' and f_cfgPath(old) ~= '' then
		p.dummyPath = f_cfgPath(old)
		print('Dojo: [Config] ' .. old .. ' has been renamed ' .. p.dummyKey .. '; please update config.ini.')
	end
end

-- The profile in force (f_useProfile); its opts are the player's preferences for it.
dojo.track = 'trials'
-- Whether the track in force is demonstrations-only (set on entry).
dojo.demoOnly = false
dojo.profile = dojo.t_profiles.trials

-- True while the engine runs one of this module's modes.
function dojo.f_inMode()
	for _, id in ipairs(dojo.t_profileOrder) do
		local p = dojo.t_profiles[id]
		if p.enabled and gameMode(p.gamemode) then
			return true
		end
	end
	return false
end

-- Persists one Player Preference the moment it changes.
function dojo.f_savePref(key, value)
	dojo.profile.opts[key] = value
	local ok, err = pcall(saveIni, dojo.ini, dojo.configPath)
	if not ok then
		print('Dojo: could not write ' .. dojo.configPath .. ' (' .. tostring(err) .. ').')
	end
end

--;===========================================================
--; Progress
--;===========================================================
-- A profile's save (fresh: empty): chars[def], system[file], game.speedrun, records by lesson.key.
function dojo.f_loadProgress(p, fresh)
	local t = nil
	-- A missing file is a normal first run; only a malformed one is reported.
	if not fresh and main.f_fileExists(p.progressPath) then
		local ok
		ok, t = pcall(jsonDecode, p.progressPath)
		if not ok or type(t) ~= 'table' or type(t.chars) ~= 'table' then
			print('Dojo: could not read ' .. p.progressPath .. '; starting with no progress.')
			t = nil
		end
	end
	t = t or {chars = {}}
	t.version = 1
	if p.system then
		if type(t.system) ~= 'table' then t.system = {} end
		if type(t.game) ~= 'table' then t.game = {} end
		if type(t.game.speedrun) ~= 'table' then t.game.speedrun = {} end
	end
	return t
end

-- dojo.profile.progress is loaded when the profile is built (f_buildProfile).
local function f_saveProgress()
	-- Write the file ourselves if jsonEncode returns a string instead of writing it.
	local ok, err = pcall(jsonEncode, dojo.profile.progress, dojo.profile.progressPath)
	if ok then
		return
	end
	local ok2, str = pcall(jsonEncode, dojo.profile.progress)
	if ok2 and type(str) == 'string' then
		main.f_fileWrite(dojo.profile.progressPath, str)
		return
	end
	print('Dojo: could not write ' .. dojo.profile.progressPath .. ' (' .. tostring(err) .. ').')
end

-- Save key for a character (its lowercase def path; ref defaults to P1); nil if unresolved.
function dojo.f_charKey(ref)
	-- Menus may still be building, so every hop is checked.
	if ref == nil then ref = dojo.p1selref end
	if ref == nil and type(start.p) == 'table' and type(start.p[1]) == 'table'
		and type(start.p[1].t_selected) == 'table' and start.p[1].t_selected[1] ~= nil then
		ref = start.p[1].t_selected[1].ref
	end
	if ref == nil then
		if not dojo.charKeyWarned then
			dojo.charKeyWarned = true
			print('Dojo: no character is selected (p1selref is nil); progress will not be recorded.')
		end
		return nil
	end
	local path = nil
	local ok, res = pcall(getCharFileName, ref)
	if ok and type(res) == 'string' and res ~= '' then
		path = res
	else
		local ok2, data = pcall(start.f_getCharData, ref)
		if ok2 and type(data) == 'table' and type(data.def) == 'string' and data.def ~= '' then
			path = data.def
		end
	end
	if path == nil then
		-- Warn once, so a broken key doesn't silently drop every clear.
		if not dojo.charKeyWarned then
			dojo.charKeyWarned = true
			print('Dojo: could not resolve the def path for character ref ' .. tostring(ref)
				.. '; progress will not be recorded.')
		end
		return nil
	end
	return path:gsub('\\', '/'):lower()
end

-- A lesson's save record (no lesson: the speedrun's); create makes it, else nil until one exists.
function dojo.f_record(lesson, create, ref)
	local prog, b = dojo.profile.progress, dojo.profile.bucket
	local holders, id
	if lesson == nil and dojo.track == 'game' then
		return prog.game.speedrun
	elseif lesson ~= nil and lesson.track == 'system' and type(lesson.file) == 'string' then
		holders, id = prog.system, lesson.file
	else
		holders, id = prog.chars, dojo.f_charKey(ref)
		if id == nil then
			return nil
		end
	end
	local h = holders[id]
	if h == nil then
		if not create then
			return nil
		end
		h = {}
		holders[id] = h
	end
	if type(h[b]) ~= 'table' then h[b] = {} end
	if holders == prog.chars and type(h.speedrun) ~= 'table' then h.speedrun = {} end
	if lesson == nil then
		return h.speedrun
	end
	if h[b][lesson.key] == nil and create then
		h[b][lesson.key] = {}
	end
	return h[b][lesson.key]
end

-- Record a clear (no lesson: the speedrun) with its best time and save; ticks nil for a demo clear.
function dojo.f_markCleared(lesson, ticks)
	local rec = dojo.f_record(lesson, true)
	if rec == nil then
		return
	end
	rec.cleared = true
	if ticks ~= nil and ticks >= 0 and (rec.besttime == nil or ticks < rec.besttime) then
		rec.besttime = ticks
	end
	f_saveProgress()
end

--;===========================================================
--; Utilities and Drawing
--;===========================================================
-- Ticks as the timers show them: mm:ss:xx.
local function f_clock(ticks)
	local cs = math.floor(ticks * 100 / 60)
	return string.format('%02d:%02d:%02d', math.floor(cs / 6000) % 60, math.floor(cs / 100) % 60, cs % 100)
end

-- 'a, b, c' -> {conv(a), conv(b), conv(c)}; sep defaults to ','.
local function f_split(v, conv, sep)
	local t = main.f_strsplit(sep or ',', (v:gsub('%s+', '')))
	for k = 1, #t, 1 do
		t[k] = conv(t[k])
	end
	return t
end

-- Walk to a dojo.def node, creating any missing levels.
local function f_node(t, ...)
	local node = t
	for i = 1, select('#', ...) do
		local k = select(i, ...)
		if type(node[k]) ~= 'table' then node[k] = {} end
		node = node[k]
	end
	return node
end

--;---------- The screenpack and the Dojo's own art ----------
motif = loadMotif()

-- Reuse the engine's already-loaded screenpack sprites and sounds.
local sff = motif.Sff
local snd = motif.Snd

-- Dojo art (dojo.sff/.snd/.air), falling back to the screenpack's; loaded once.
dojo.uiDef = 'dojo.def'
local dojoSff = sff
local dojoSnd = snd
local dojoAnims = {}
local assetsLoaded = false

local function f_loadAssets()
	if assetsLoaded then
		return
	end
	assetsLoaded = true
	local base = modulePath .. 'dojo'
	if main.f_fileExists(base .. '.sff') then
		dojoSff = sffNew(searchFile(base .. '.sff', {motif.def, '', 'data/'}))
	end
	if main.f_fileExists(base .. '.snd') then
		local ok, s = pcall(sndNew, searchFile(base .. '.snd', {motif.def, '', 'data/'}))
		if ok and s ~= nil then
			dojoSnd = s
		else
			print('Dojo: could not read dojo.snd; sounds will come from the screenpack instead.')
		end
	end
	local loaded = false
	for _, v in ipairs({
		{motif.def, sff},
		{base .. '.air', dojoSff},
		{modulePath .. dojo.uiDef, dojoSff},
	}) do
		local path, animSff = v[1], v[2]
		local found = path == motif.def
		if not found and main.f_fileExists(path) then
			path, found = searchFile(path, {motif.def, '', 'data/'}), true
		end
		if found then
			local ok, t = pcall(loadAnimTable, path, animSff)
			if ok and type(t) == 'table' then
				loaded = true
				for no, act in pairs(t) do
					dojoAnims[no] = act
				end
			else
				print('Dojo: could not read actions from ' .. tostring(path) .. '.')
			end
		end
	end
	if not loaded then
		print('Dojo: no actions could be read; "anim" parameters will be ignored.')
	end
end

--;---------- Drawing ----------
-- Until a profile is built (in Startup) the canvas is a plain default.
dojo.ui = {}
dojo.mtlcx = 320
dojo.mtlcy = 240

-- The canvas is mtlcy tall and vislcx wide; every draw sets localcoord, then pos, then scale.
dojo.vislcx = dojo.mtlcx

-- Layers run from -1 (behind everything) to 2 (in front of everything).
local function f_clampLayerno(n)
	n = tonumber(n)
	if n == nil then
		return 0
	end
	return math.max(-1, math.min(2, math.floor(n)))
end

-- Break str at spaces so no line is wider than width canvas units. The engine only wraps its own
-- screens' text, never text set from Lua. Each break replaces one space, so the length is unchanged.
local function f_wrapText(ti, str, width, xscale)
	local out = {}
	-- Kept in a local: the engine's Lua crashes when gsub and gmatch are chained in the for line.
	local src = str:gsub('\\n', '\n') .. '\n'
	for para in src:gmatch('([^\n]*)\n') do
		local line = ''
		for spaces, word in para:gmatch('([ \t]*)([^ \t]*)') do
			local longer = line .. spaces .. word
			if word ~= '' and spaces ~= '' and line:find('[^ \t]') and textImgGetTextWidth(ti, longer) * xscale > width then
				out[#out + 1] = line .. spaces:sub(2)
				line = word
			else
				line = longer
			end
		end
		out[#out + 1] = line
	end
	return table.concat(out, '\n')
end

-- Draw a text node at its pos, or at x, y plus offset ('exact': no offset; 'wrap': wrap in its window;
-- 'box': offset from its window's corner, wrapped to its width but not clipped to its height).
-- shown draws only that many characters, wrapped as the whole text is so words don't jump lines.
local function f_drawText(node, str, x, y, mode, shown)
	if str == nil or str == '' then
		return
	end
	local t = node.TextData
	if t == nil then
		local font = type(node.font) == 'table' and node.font or {-1}
		t = {ti = textImgNew(), font = font[1] or -1, align = font[3] or 0}
		if t.font ~= -1 and motif.Fnt[t.font] ~= nil then
			textImgSetFont(t.ti, motif.Fnt[t.font])
		end
		textImgSetBank(t.ti, font[2] or 0)
		textImgSetAlign(t.ti, t.align)
		textImgSetColor(t.ti, font[4] or 255, font[5] or 255, font[6] or 255, font[7] or 255)
		textImgSetLayerno(t.ti, f_clampLayerno(node.layerno))
		textImgSetXShear(t.ti, node.xshear or 0)
		textImgSetAngle(t.ti, node.angle or 0)
		node.TextData = t
	end
	if t.font == -1 then
		return
	end
	local px, py = x, y
	if x == nil then
		local home = type(node.pos) == 'table' and node.pos or node.offset or {0, 0}
		px, py = home[1] or 0, home[2] or 0
	elseif mode ~= 'exact' and type(node.offset) == 'table' then
		px, py = x + (node.offset[1] or 0), y + (node.offset[2] or 0)
	end
	local scale = type(node.scale) == 'table' and node.scale or {1, 1}
	textImgSetLocalcoord(t.ti, dojo.vislcx, dojo.mtlcy)
	local w = (mode == 'wrap' or mode == 'box') and node.window or nil
	if mode == 'box' and type(w) == 'table' then
		px, py = px + w[1], py + w[2]
	end
	if type(w) == 'table' and w[1] ~= w[3] then
		-- Both corners from x, y; the engine takes x1, y1, x2, y2.
		if mode == 'wrap' then
			textImgSetWindow(t.ti, x + w[1], y + w[2], x + w[3], y + w[4])
		end
		-- The room from the text's position to the window's edges, by alignment.
		local left, right = px - (x + w[1]), x + w[3] - px
		local width = (t.align == 0 and math.min(left, right) * 2) or (t.align < 0 and left) or right
		if width > 0 then
			if t.source ~= str or t.width ~= width then
				t.source, t.width = str, width
				t.wrapped = f_wrapText(t.ti, str, width, math.abs(scale[1] or 1))
			end
			str = t.wrapped
		end
	end
	if shown ~= nil then
		str = str:sub(1, shown)
	end
	-- MUGEN nudge: align -1 text sits one unit further right.
	textImgSetPos(t.ti, px + (t.align == -1 and 1 or 0), py)
	textImgSetScale(t.ti, scale[1] or 1, scale[2] or 1)
	if str ~= t.text then
		textImgSetText(t.ti, str)
		t.text = str
	end
	textImgDraw(t.ti)
end

-- An art node's anim (anim action, else spr), cached on the node; Dojo's own art by default.
local function f_anim(node, sffData, anims)
	if node.AnimData == nil then
		local spr = node.spr
		if type(spr) == 'string' then
			if spr == '' then
				spr = nil
			else
				spr = {tonumber(spr:match('^([0-9]+)')), 0}
			end
		elseif type(spr) == 'table' and #spr == 1 then
			if type(spr[1]) == 'string' then
				spr = {tonumber(spr[1]:match('^([0-9]+)')), 0}
			else
				spr = {spr[1], 0}
			end
		end
		anims = anims or dojoAnims
		if type(node.anim) == 'number' and node.anim >= 0 and anims[node.anim] ~= nil then
			node.AnimData = animNew(sffData or dojoSff, anims[node.anim])
		elseif type(spr) == 'table' and #spr > 0 then
			node.AnimData = animNew(sffData or dojoSff, spr[1] .. ', ' .. spr[2] .. ', 0, 0, -1')
		else
			node.AnimData = animNew(sffData or dojoSff, '-1,0, 0,0, -1')
		end
		-- The engine finds the sprite on the first update; without it animGetSpriteInfo returns nothing.
		animUpdate(node.AnimData)
	end
	return node.AnimData
end

-- Draw an art node at x, y plus offset, clipped to its window; palfx tints, sx overrides x scale.
local function f_drawAnim(node, x, y, palfx, sx)
	if type(node) ~= 'table' then
		return
	end
	local a = f_anim(node)
	local offset = type(node.offset) == 'table' and node.offset or {0, 0}
	local scale = type(node.scale) == 'table' and node.scale or {1, 1}
	local px, py = x + offset[1], y + offset[2]
	if palfx ~= nil then
		animReset(a)
		animSetPalFX(a, {time = 1, add = palfx.add, mul = palfx.mul, sinadd = palfx.sinadd,
			invertall = palfx.invertall, color = palfx.color})
	end
	animSetLocalcoord(a, dojo.vislcx, dojo.mtlcy)
	animSetPos(a, px, py)
	animSetScale(a, sx or scale[1], scale[2])
	animSetFacing(a, node.facing or 1)
	local w = node.window
	if type(w) == 'table' and (w[1] ~= 0 or w[2] ~= 0 or w[3] ~= 0 or w[4] ~= 0) then
		animSetWindow(a, px + w[1], py + w[2], px + w[3], py + w[4])
	else
		animSetWindow(a, 0, 0, dojo.vislcx, dojo.mtlcy)
	end
	animSetLayerno(a, f_clampLayerno(node.layerno))
	animUpdate(a)
	animDraw(a)
end

-- Fill an overlay node's window from x, y with its col and alpha, when visible.
local function f_drawRect(node, x, y)
	if type(node) ~= 'table' or not f_bool(node.visible, false) then
		return
	end
	local w = node.window
	if type(w) ~= 'table' or w[1] == w[3] or w[2] == w[4] then
		return
	end
	node.RectData = node.RectData or rectNew()
	rectSetLocalcoord(node.RectData, dojo.vislcx, dojo.mtlcy)
	rectSetColor(node.RectData, node.col[1], node.col[2], node.col[3])
	rectSetAlpha(node.RectData, node.alpha[1], node.alpha[2])
	rectSetLayerno(node.RectData, f_clampLayerno(node.layerno))
	rectSetWindow(node.RectData, x + w[1], y + w[2], x + w[3], y + w[4])
	rectDraw(node.RectData)
end

-- A character's sprites and actions from its def's [Files], cached; nil if unreadable.
local t_charArt = {}
local function f_charArt(ref)
	if ref == nil then
		return nil
	end
	if t_charArt[ref] == nil then
		t_charArt[ref] = false
		local ok, def = pcall(getCharFileName, ref)
		local okText, src = false, nil
		if ok and type(def) == 'string' and def ~= '' then
			okText, src = pcall(loadText, def)
		end
		if okText and type(src) == 'string' then
			local files, section = {}, nil
			for line in src:gmatch('[^\r\n]+') do
				line = line:gsub(';.*$', '')
				local sec = line:match('^%s*%[%s*(.-)%s*%]')
				if sec ~= nil then
					section = sec:lower()
				elseif section == 'files' then
					local k, v = line:match('^%s*(%a+)%s*=%s*(.-)%s*$')
					if k ~= nil then
						files[k:lower()] = v:gsub('"', '')
					end
				end
			end
			local dir = def:gsub('\\', '/'):match('^(.*/)') or ''
			local okSff, charSff = false, nil
			if files.sprite ~= nil and files.sprite ~= '' then
				okSff, charSff = pcall(sffNew, dir .. files.sprite)
			end
			if okSff and charSff ~= nil then
				local anims = {}
				if files.anim ~= nil and files.anim ~= '' then
					local okAir, t = pcall(loadAnimTable, dir .. files.anim, charSff)
					if okAir and type(t) == 'table' then
						anims = t
					end
				end
				t_charArt[ref] = {sff = charSff, anims = anims}
			else
				print('Dojo: could not read the sprites of ' .. tostring(def) .. ' for a portrait.')
			end
		end
	end
	return t_charArt[ref] or nil
end

-- Build a portrait's anim from its source: system (the Dojo's art), char (P1's) or dummy (P2's).
-- False when that character's art can't be read.
local function f_portraitAnim(node, source)
	if source ~= 'char' and source ~= 'dummy' then
		f_anim(node)
		return true
	end
	local art = f_charArt(source == 'dummy' and dojo.p2selref or dojo.p1selref)
	if art == nil then
		return false
	end
	f_anim(node, art.sff, art.anims)
	return true
end

local t_glyphAnims = {}
local glyphSffOk = nil
local function f_glyphAnim(sub, key)
	local g = motif.glyphs[key]
	if g == nil then
		return nil
	end
	if type(g.Spr) ~= 'table' or tonumber(g.Spr[1]) == nil or tonumber(g.Spr[1]) < 0 then
		return g.AnimData
	end
	if glyphSffOk == nil then
		-- Only use private glyph anims once the motif's glyph sff is confirmed usable.
		local ok, info = pcall(function()
			return animGetSpriteInfo(animNew(motif.GlyphsSff, g.Spr[1] .. ', ' .. g.Spr[2] .. ', 0, 0, -1'), g.Spr[1], g.Spr[2])
		end)
		glyphSffOk = ok and info ~= nil
		if not glyphSffOk then
			print('Dojo: motif glyph sprites are unreadable; step palfx will not apply to glyphs.')
		end
	end
	if not glyphSffOk then
		return g.AnimData
	end
	local id = sub .. '|' .. key
	if t_glyphAnims[id] == nil then
		t_glyphAnims[id] = animNew(motif.GlyphsSff, g.Spr[1] .. ', ' .. g.Spr[2] .. ', 0, 0, -1')
	end
	return t_glyphAnims[id]
end

--;===========================================================
--; UI Building and Aspect Ratio Handling
--;===========================================================
-- Old dojo.def spellings mapped to the neutral names; existing neutral keys win.
dojo.t_uiAliases = {
	{'tutoriallocalcoord', 'localcoord'},
	{'trialslocalcoord', 'localcoord'},
	{'tutoriallistdisplay', 'listdisplay'},
	{'trialslistdisplay', 'listdisplay'},
	{'lessontitle', 'title'},
	{'trialtitle', 'title'},
	{'lessonsteps', 'steps'},
	{'trialsteps', 'steps'},
	{'lessoncounter', 'counter'},
	{'trialcounter', 'counter'},
	{'totallessontimer', 'totaltimer'},
	{'totaltrialtimer', 'totaltimer'},
	{'currentlessontimer', 'currenttimer'},
	{'currenttrialtimer', 'currenttimer'},
	{'lessonreset', 'reset'},
	{'trialreset', 'reset'},
	{'tutorialmenu', 'menu'},
	{'trialsmenu', 'menu'},
	{'counter', 'notutorialdata', 'nodata'},
	{'counter', 'notrialsdata', 'nodata'},
}

-- Lay one section over another: blocks merge key by key, lists and values replace.
local function f_overlayUI(base, over)
	for k, v in pairs(over) do
		if type(v) == 'table' and v[1] == nil and type(base[k]) == 'table' and base[k][1] == nil then
			f_overlayUI(base[k], v)
		else
			base[k] = v
		end
	end
	return base
end

-- Resolve per-mode keys (x.trials / x.tutorial) for profile id, else the plain __value.
dojo.t_modeSuffixes = {trials = true, tutorial = true}
local function f_resolveModeKeys(node, id)
	if type(node) ~= 'table' then
		return node
	end
	local hasVariant = false
	for k in pairs(dojo.t_modeSuffixes) do
		if node[k] ~= nil then
			hasVariant = true
			break
		end
	end
	if hasVariant then
		if node[id] ~= nil then
			return f_resolveModeKeys(node[id], id)
		end
		return node.__value
	end
	node.__order = nil
	node.__value = nil
	for k, v in pairs(node) do
		node[k] = f_resolveModeKeys(v, id)
	end
	return node
end

-- Read a profile's UI from dojo.def: [Dojo] plus its own section, old names moved, [Options] on top.
local function f_readUI(p)
	local path = modulePath .. dojo.uiDef
	local ok, ini = pcall(loadIni, path, true, true)
	if not ok or type(ini) ~= 'table' then
		print('Dojo: could not read ' .. path .. '; the ' .. p.label .. ' UI falls back to defaults.')
		ini = {}
	end
	for sec, t in pairs(ini) do
		ini[sec] = f_resolveModeKeys(t, p.id)
	end
	local sections = p.uiSections
	if type(ini[sections[1]]) ~= 'table' and type(ini.trials_mode) == 'table' then
		sections = {'trials_mode'}
		for i = 2, #p.uiSections do
			if p.uiSections[i] ~= 'trials_mode' then
				table.insert(sections, p.uiSections[i])
			end
		end
	end
	local root = {}
	for i, sec in ipairs(sections) do
		local t = ini[sec]
		if type(t) == 'table' then
			-- Move an old spelling to its neutral name unless that key exists.
			for _, a in ipairs(dojo.t_uiAliases) do
				local node, from, to = t, a[1], a[2]
				if #a == 3 then
					node, from, to = t[a[1]], a[2], a[3]
				end
				if type(node) == 'table' and node[from] ~= nil then
					if node[to] == nil then
						node[to] = node[from]
					end
					node[from] = nil
				end
			end
			f_overlayUI(root, t)
		elseif i == 1 then
			print('Dojo: ' .. path .. ' has no [' .. sec:gsub('_', ' ') .. '] section; the ' .. p.label .. ' UI falls back to defaults.')
		end
	end
	local o = p.opts
	root.layout = tostring(o.Layout):lower() == 'horizontal' and 'horizontal' or 'vertical'
	root.resetonsuccess = f_bool(o.ResetOnSuccess, false)
	if type(root.textbox) ~= 'table' then root.textbox = {} end
	if o.Textboxes ~= nil then
		root.textbox.visible = tostring(o.Textboxes):lower() ~= 'hide'
	end
	local lc = type(root.localcoord) == 'table' and root.localcoord or {}
	root.localcoord = {tonumber(lc[1]) or 320, tonumber(lc[2]) or 240}
	return root
end

--;---------- Defaults ----------

-- Fill a node's missing keys from spec; table defaults are copied and complete partial lists.
local function f_defaults(node, spec)
	for k, d in pairs(spec) do
		if type(d) == 'table' then
			if type(node[k]) ~= 'table' then
				node[k] = {}
			end
			for i, di in ipairs(d) do
				node[k][i] = tonumber(node[k][i]) or di
			end
		elseif type(d) == 'number' then
			node[k] = tonumber(node[k]) or d
		elseif node[k] == nil then
			node[k] = d
		end
	end
	return node
end

-- Default everything dojo.def may leave out; text fonts default to -1 (draws nothing).
local function f_uiDefaults(ui)
	local lx, ly = ui.localcoord[1], ui.localcoord[2]
	local cx, cy = lx / 2, ly / 2
	local palfx = {add = {0, 0, 0}, mul = {256, 256, 256}, sinadd = {0, 0, 0, 0}, invertall = 0, color = 256}
	-- When the lesson list shows: select (pre-fight), start (over the match) or off.
	ui.listdisplay = tostring(ui.listdisplay or ''):lower()
	if ui.listdisplay ~= 'select' and ui.listdisplay ~= 'off' then
		ui.listdisplay = 'start'
	end

	-- Lesson select menu.
	local m = f_defaults(f_node(ui, 'menu'), {pos = {0, 0}, spacing = {0, 20}, layerno = 2})
	m.visibleitems = math.max(1, tonumber(m.visibleitems) or 10)
	m.headerdisplay = tostring(m.headerdisplay or ''):lower() == 'sidebyside' and 'sidebyside' or 'default'
	f_defaults(f_node(m, 'header'), {spacing = {120, 0}})
	f_defaults(f_node(m, 'header', 'value'), {text = '%s'})
	-- Restyles inherit what they leave out from the style they restyle.
	for _, r in ipairs({
		{{'header', 'active', 'text'}, {'header', 'text'}},
		{{'header', 'active', 'value'}, {'header', 'value'}},
		{{'header', 'active', 'bg'}, {'header', 'bg'}},
		{{'item', 'locked', 'text'}, {'item', 'text'}},
	}) do
		local node, base = f_node(m, unpack(r[1])), f_node(m, unpack(r[2]))
		for k, v in pairs(base) do
			if node[k] == nil then node[k] = v end
		end
	end
	for _, path in ipairs({
		{'bg'}, {'front'}, {'cursor'}, {'header'}, {'header', 'bg'}, {'header', 'active', 'bg'},
		{'item', 'bg'}, {'item', 'active', 'bg'},
	}) do
		f_defaults(f_node(m, unpack(path)), {offset = {0, 0}, layerno = m.layerno})
	end
	-- Status marks and arrows draw as art when they name some, else as text.
	for _, path in ipairs({
		{'title'}, {'besttime'}, {'header', 'text'}, {'header', 'value'},
		{'header', 'active', 'text'}, {'header', 'active', 'value'},
		{'item', 'text'}, {'item', 'active', 'text'}, {'item', 'selected', 'text'}, {'item', 'locked', 'text'},
		{'status', 'cleared'}, {'status', 'uncleared'}, {'status', 'locked'}, {'arrow', 'up'}, {'arrow', 'down'},
	}) do
		f_defaults(f_node(m, unpack(path)), {offset = {0, 0}, font = {-1}, scale = {1, 1}, text = '', layerno = m.layerno})
	end
	f_defaults(f_node(m, 'status'), {offset = {0, 0}})
	-- The rect under the cursor row; window relative to the row, zero size draws nothing.
	f_defaults(f_node(m, 'item', 'active', 'overlay'),
		{window = {0, 0, 0, 0}, col = {255, 255, 255}, alpha = {32, 255}, visible = true, layerno = m.layerno})
	-- A category restyle (menu.item.<id> / menu.header.<id>) inherits from the plain style.
	local notCats = {text = true, bg = true, active = true, selected = true, locked = true,
		overlay = true, value = true, spacing = true, offset = true}
	local restyled = {
		item = {{'text'}, {'bg'}, {'active', 'text'}, {'active', 'bg'}, {'active', 'overlay'}, {'selected', 'text'}},
		header = {{'text'}, {'value'}, {'bg'}, {'active', 'text'}, {'active', 'value'}, {'active', 'bg'}},
	}
	for group, paths in pairs(restyled) do
		for cat, restyle in pairs(m[group]) do
			if type(cat) == 'string' and type(restyle) == 'table' and not notCats[cat] then
				for _, path in ipairs(paths) do
					local declared = restyle
					for _, k in ipairs(path) do
						declared = type(declared) == 'table' and declared[k] or nil
					end
					if type(declared) == 'table' then
						for k, v in pairs(f_node(m, group, unpack(path))) do
							if declared[k] == nil then declared[k] = v end
						end
					end
				end
			end
		end
	end
	f_defaults(f_node(m, 'overlay'), {window = {0, 0, lx, ly}, col = {0, 0, 0}, alpha = {0, 128}, layerno = 0})

	-- Steps: per-state bg and palfx; horizontal glyphs always align 1.
	for _, sub in ipairs({'upcomingstep', 'currentstep', 'completedstep'}) do
		for _, layout in ipairs({'vertical', 'horizontal'}) do
			local bg = f_defaults(f_node(ui, sub, layout, 'bg'), {offset = {0, 0}, scale = {1, 1}})
			f_defaults(f_node(bg, 'palfx'), palfx)
			f_defaults(f_node(ui, sub, layout, 'glyphs', 'palfx'), palfx)
			if layout == 'horizontal' then
				f_defaults(f_node(bg, 'tail'), {offset = {0, 0}, scale = {1, 1}})
				f_defaults(f_node(bg, 'head'), {offset = {0, 0}, scale = {1, 1}})
			end
		end
	end
	for _, layout in ipairs({'vertical', 'horizontal'}) do
		local g = f_defaults(f_node(ui, 'glyphs', layout), {offset = {0, 0}, scale = {1, 1}, spacing = {0, 0}, align = 1})
		if layout == 'horizontal' then g.align = 1 end
	end
	-- The palfx the select screen grays portraits with.
	f_defaults(f_node(ui, 'selscreenpalfx'), palfx)

	-- Instruction pages, hints, demo labels and rep counter; each page builds its own portrait.
	local ins = f_defaults(f_node(ui, 'instructions'), {pos = {cx, cy}, snd = {-1, 0}})
	f_defaults(f_node(ins, 'overlay'), {visible = true, window = {-cx, -cy, cx, cy}, col = {0, 0, 0}, alpha = {0, 160}, layerno = 2})
	f_defaults(f_node(ins, 'text'), {window = {-cx * 0.6, -cy * 0.4, cx * 0.6, cy * 0.4}, drawspeed = 0})
	f_defaults(f_node(ins, 'page'), {snd = {-1, 0}})
	local por = f_defaults(f_node(ins, 'portrait'), {offset = {0, 0}, scale = {1, 1}, window = {0, 0, 0, 0}, facing = 1, layerno = 2})
	-- Portrait sources: system (the Dojo's art), char (P1's) or dummy (P2's).
	for _, v in ipairs({{por, 'instructions', 'system'}, {f_node(ui, 'textbox', 'portrait'), 'textbox', 'char'}}) do
		local src = tostring(v[1].source or v[3]):lower():gsub('"', '')
		if src ~= 'system' and src ~= 'char' and src ~= 'dummy' then
			print('Dojo: ' .. v[2] .. '.portrait.source must be "system", "char" or "dummy"; using "' .. v[3] .. '".')
			src = v[3]
		end
		v[1].source = src
	end
	f_defaults(f_node(ui, 'textbox', 'text'), {drawspeed = 0})
	f_defaults(f_node(ui, 'hint'), {pos = {cx, ly - 40}})
	f_defaults(f_node(ui, 'hint', 'text'), {window = {0, 0, 0, 0}})
	f_defaults(f_node(ui, 'demo'), {pos = {cx, 80}})
	f_defaults(f_node(ui, 'demoprompt'), {pos = {cx, ly - 80}})
	f_defaults(f_node(ui, 'demoonlyprompt'), {pos = {cx, ly - 80}})
	f_defaults(f_node(ui, 'demoonlyprompt', 'text'), {last = 'Confirm: lesson list    Back: instructions'})
	f_defaults(f_node(ui, 'repcounter'), {pos = {cx, 40}})
	-- The step counter sits at pos, or with showoncurrentstep at offset from the current step.
	local srep = f_defaults(f_node(ui, 'steprepcounter'), {pos = {cx, 60}, offset = {0, 0}})
	srep.showoncurrentstep = f_bool(srep.showoncurrentstep, false)
	-- pos (or offset) alone places the rep counters; their text offset is ignored.
	f_node(ui, 'repcounter', 'text').offset = {0, 0}
	f_node(ui, 'steprepcounter', 'text').offset = {0, 0}
	for _, n in ipairs({f_node(ins, 'bg'), f_node(ins, 'front'), f_node(ui, 'hint', 'bg'), f_node(ui, 'demo', 'bg'), f_node(ui, 'record', 'bg')}) do
		f_defaults(n, {offset = {0, 0}, layerno = 2})
	end
	for _, t in ipairs({
		{f_node(ins, 'title'), '%s', 2},
		{ins.text, '', 2},
		{ins.page, '%s/%t', 2},
		{f_node(ins, 'prompt'), '', 2},
		{ui.hint.text, '%s'},
		{f_node(ui, 'demo', 'text'), 'DEMO'},
		{f_node(ui, 'demoprompt', 'text'), 'Pause and pick Watch Demo to see it done'},
		{ui.demoonlyprompt.text, 'Confirm: next lesson    Back: instructions'},
		{ui.repcounter.text, '%s/%t'},
		{ui.steprepcounter.text, '%s/%t'},
	}) do
		f_defaults(t[1], {offset = {0, 0}, font = {-1}, scale = {1, 1}, text = t[2], layerno = t[3]})
	end
	-- The recording label and countdown take what they leave out from the demo label, except their strings.
	local rec = f_node(ui, 'record')
	if rec.pos == nil and rec.anchor == nil then
		rec.anchor = ui.demo.anchor
	end
	f_defaults(rec, {pos = ui.demo.pos})
	local count = f_defaults(f_node(ui, 'recordcountdown'), {pos = {cx, cy}})
	f_defaults(f_node(count, 'text'), {text = 'Recording in %s', offset = {0, 0}})
	f_defaults(f_node(rec, 'text'), {text = 'REC %s', dummy = 'REC DUMMY %s',
		wait = 'REC - waiting for input (pause to stop)', dummywait = 'REC DUMMY - waiting for input (pause to stop)'})
	for k, v in pairs(ui.demo.text) do
		for _, node in ipairs({rec.text, count.text}) do
			if node[k] == nil and k ~= 'text' and k ~= 'TextData' then node[k] = v end
		end
	end
end

--;---------- Anchors ----------
-- How x follows the canvas width: left keeps x, right its edge distance, center its fraction.
local t_anchorFactor = {left = 0, center = 0.5, right = 1}

-- The profile's anchored x values with their authored values, so relayouts never drift.
local function f_uiAnchors(ui)
	local lx = ui.localcoord[1]
	local list = {}
	local factors = {}
	for _, path in ipairs({
		{'counter'}, {'totaltimer'}, {'currenttimer'}, {'repcounter'}, {'steprepcounter'}, {'reset', 'text'}, {'success'},
		{'allclear'}, {'textbox'}, {'menu'}, {'record'}, {'recordcountdown'},
		{'instructions'}, {'hint'}, {'demo'}, {'demoprompt'}, {'demoonlyprompt'},
		{'title', 'vertical'}, {'steps', 'vertical'}, {'title', 'horizontal'}, {'steps', 'horizontal'},
	}) do
		local node = f_node(ui, unpack(path))
		local pos = node.pos
		if type(pos) == 'table' and type(pos[1]) == 'number' then
			local a = tostring(node.anchor or ''):lower()
			if t_anchorFactor[a] == nil then
				a = (pos[1] <= lx / 3 and 'left') or (pos[1] >= lx * 2 / 3 and 'right') or 'center'
			end
			factors[node] = t_anchorFactor[a]
			list[#list + 1] = {t = pos, i = 1, orig = pos[1], factor = factors[node]}
		end
	end
	for _, w in ipairs({
		{f_node(ui, 'steps', 'vertical', 'window'), 'withouttextbox'},
		{f_node(ui, 'steps', 'vertical', 'window'), 'withtextbox'},
		{f_node(ui, 'steps', 'horizontal', 'window'), 'withouttextbox'},
		{f_node(ui, 'steps', 'horizontal', 'window'), 'withtextbox'},
		{f_node(ui, 'menu', 'overlay'), 'window'},
	}) do
		local t = w[1][w[2]]
		if type(t) == 'table' and type(t[3]) == 'number' then
			list[#list + 1] = {t = t, i = 1, orig = t[1], factor = 0}
			list[#list + 1] = {t = t, i = 3, orig = t[3], factor = 1}
		end
	end
	-- An instructions overlay as wide as the canvas stays that wide; its window is relative to the
	-- moving pos, so each edge takes that shift back out. A narrower one just moves with the pages.
	local ins = ui.instructions
	local w, x, f = ins.overlay.window, ins.pos[1], factors[ins]
	if x + w[1] <= 0 and x + w[3] >= lx then
		list[#list + 1] = {t = w, i = 1, orig = w[1], factor = -f}
		list[#list + 1] = {t = w, i = 3, orig = w[3], factor = 1 - f}
	end
	return list
end

-- Follow the live aspect: canvas as wide as the screen (min 4:3), anchored x values moved to match.
function dojo.f_syncAspect()
	local aspect = dojo.mtlcx / dojo.mtlcy
	local ok, w, h = pcall(function() return screenWidth(), screenHeight() end)
	if ok and type(w) == 'number' and type(h) == 'number' and w > 0 and h > 0 then
		aspect = w / h
	end
	dojo.vislcx = math.max(dojo.mtlcy * 4 / 3, dojo.mtlcy * aspect)
	local p = dojo.profile
	if p.anchored == nil or p.vislcx == dojo.vislcx then
		return
	end
	p.vislcx = dojo.vislcx
	for _, v in ipairs(p.anchored) do
		v.t[v.i] = v.orig + (dojo.vislcx - dojo.mtlcx) * v.factor
	end
end

--;---------- Building and switching profiles ----------
-- Build a profile: its UI, anchors and saved progress.
function dojo.f_buildProfile(p)
	f_loadAssets()
	p.ui = f_readUI(p)
	f_uiDefaults(p.ui)
	p.anchored = f_uiAnchors(p.ui)
	-- The canvas width the anchored x values are laid out for.
	p.vislcx = p.ui.localcoord[1]
	p.progress = dojo.f_loadProgress(p)
	p.built = true
end

-- Put a profile in force (building it if needed); dojo.profile/ui/mtlcx/mtlcy then point at it.
function dojo.f_useProfile(p)
	if not p.built then
		dojo.f_buildProfile(p)
	end
	dojo.profile = p
	dojo.ui = p.ui
	dojo.mtlcx, dojo.mtlcy = p.ui.localcoord[1], p.ui.localcoord[2]
	dojo.f_syncAspect()
	dojo.f_menuValueNames()
end

--;===========================================================
--; Lesson Files Parsing
--;===========================================================
-- Lesson files: [Lesson, name] (or [TrialDef, name]) sections; trial* keys alias lesson*.

-- Language-suffixed keys, resolved at file end.
local t_multilingual = {
	['lesson.textbox'] = true,
	['lesson.hint'] = true,
}

-- lesson.* keys holding a whole number of frames (or a count), 0 or more.
local t_lessonCounts = {
	dummyjumpdelay = 'jumpdelay',
	dummybuttondelay = 'buttondelay',
	['repeat'] = 'reps',
	hintafter = 'hintafter',
	demoafter = 'demoafter',
	dummyscriptdelay = 'dummyscriptdelay',
}

-- lessonstep list fields: commas separate microsteps; id lists take '|' alternatives.
local t_stepIdLists = {stateno = true, animno = true, projid = true, p2stateno = true}
local t_stepNumLists = {hitcount = true, validfortickcount = true}
local t_stepBoolLists = {isthrow = true, iscounterhit = true, ishelper = true, isproj = true, isguarded = true}
local t_guardValues = {any = true, high = true, low = true, air = true}

-- Chapter ids that collide with a menu.item / menu.header key get a trailing underscore.
local t_reservedCats = {all = true, other = true, text = true, bg = true, active = true, selected = true,
	overlay = true, locked = true, value = true, spacing = true, offset = true}

-- Chapter display names by id, filled as files are read.
dojo.chapterNames = dojo.chapterNames or {}

local function f_newLesson(name)
	return {
		name = name,
		dummymode = "stand",
		guardmode = "none",
		buttonjam = "none",
		buttondelay = nil, -- resolved per mode when the Lesson starts
		jumpdelay = dojo.jumpDelayDefault,
		active = false,
		complete = false,
		p1life = -1,
		p2life = -1,
		playerpos = nil,
		dummypos = nil,
		playerposoffset = {0,0},
		dummyposoffset = {0,0},
		showforvar = {nil},
		showforval = {nil},
		elapsedtime = 0,
		textbox = "",
		starttick = roundTime()+1,
		steps = {},
		-- Tutorial Mode additions
		chapter = "",
		showforchars = nil, -- lowercase names / folders / def paths; nil = everyone
		playerchar = nil, -- Game Tutorial: forced P1 (select.def spelling)
		dummychar = nil,  -- Game Tutorial: forced P2 (select.def spelling)
		stage = nil, -- Game Tutorial: forced stage (select.def spelling)
		reps = 1,        -- clears needed (lesson.repeat)
		repsdone = 0,
		stickysteps = false, -- passed steps stay passed; each step is judged on its own
		hint = "",
		hintafter = 0,   -- failures before the hint shows; 0 = shown from the start
		demoafter = 0,   -- failures before the demo is offered; 0 = never offered
		fails = 0,
		demoscript = "",
		dummyscript = "",
		dummyscriptloop = false,
		dummyscriptdelay = 0,
		pages = {},
	}
end

local function f_newStep()
	return {
		numofmicrosteps = 1,
		reps = 1,        -- times the step must be done (step.N.repeat, stickysteps only)
		repsdone = 0,
		text = "",
		glyphs = "",
		stateno = {},
		animno = {},
		projid = {},
		p2stateno = {},
		hitcount = {},
		stephitscount = {},
		comboCountonstep = {},
		isthrow = {},
		ishelper = {},
		isproj = {},
		iscounterhit = {},
		isguarded = {},
		guard = {},
		validfortickcount = {},
		validforvar = {},
		validforval = {},
		glyphline = {
			vertical = {glyph = {}, width = {}, alignOffset = {}, lengthOffset = {}, scale = {}},
			horizontal = {glyph = {}, width = {}, alignOffset = {}, lengthOffset = {}, scale = {}},
		},
	}
end

-- Picks the text for the configured language: .<lang>, then .en, then the bare key.
local function f_pickLang(cands, lang)
	if cands == nil then
		return nil
	end
	return cands[lang] or cands.en or cands['']
end

-- Parse a lesson file into {lessons}, or nil; gating comes from config.ini [Gating].
function dojo.f_parseFile(path, track, label)
	local ok, src = pcall(loadText, path)
	if not ok or type(src) ~= 'string' then
		print('Dojo: could not read lesson file ' .. tostring(path) .. '.')
		return nil
	end
	label = label or path
	local lang = tostring(gameOption('Config.Language') or 'en'):lower()
	local function warn(msg)
		print('Dojo: ' .. label .. ' - ' .. msg)
	end

	local out = {lessons = {}}
	local section = nil      -- 'lesson' | 'unknown'
	local lesson = nil       -- the lesson being read
	local ml = nil           -- multilingual candidates for the current lesson: ml[key][suffix]
	local steps = nil        -- sparse steps of the current lesson, keyed by number
	local pageml = nil       -- page candidates: pageml[n][field][suffix]
	local names = {}         -- dupe counter, for progress keys

	local function closeSection()
		if section == 'lesson' and lesson ~= nil then
			lesson.textbox = f_pickLang(ml['lesson.textbox'], lang) or ''
			lesson.hint = f_pickLang(ml['lesson.hint'], lang) or ''
			-- Steps may be written in any order; they are numbered 1..n and a gap is reported.
			local max = 0
			for n in pairs(steps) do
				if n > max then max = n end
			end
			for n = 1, max, 1 do
				local s = steps[n]
				if s == nil then
					warn('"' .. lesson.name .. '" has no step.' .. n .. '; the steps after it are numbered down.')
				else
					local step = s.step
					step.text = f_pickLang(s.text, lang) or ''
					if step.reps > 1 and not lesson.stickysteps then
						warn('"' .. lesson.name .. '" sets step.' .. n .. '.repeat, which needs stickysteps = true; it is ignored.')
						step.reps = 1
					end
					-- Microstep count from the id lists; unset microstep fields get defaults.
					step.numofmicrosteps = math.max(1, #step.stateno, #step.animno, #step.projid, #step.p2stateno, #step.guard)
					for k = 1, step.numofmicrosteps, 1 do
						if step.stephitscount[k] == nil then step.stephitscount[k] = 0 end
						if step.comboCountonstep[k] == nil then step.comboCountonstep[k] = 0 end
						if step.hitcount[k] == nil then step.hitcount[k] = 1 end
						for f in pairs(t_stepBoolLists) do
							if step[f][k] == nil then step[f][k] = false end
						end
					end
					lesson.steps[#lesson.steps + 1] = step
				end
			end
			local pmax = 0
			for n in pairs(pageml) do
				if n > pmax then pmax = n end
			end
			for n = 1, pmax, 1 do
				local p = pageml[n]
				if p ~= nil then
					lesson.pages[#lesson.pages + 1] = {
						title = f_pickLang(p.title, lang) or '',
						text = f_pickLang(p.text, lang) or '',
						portrait = p.portrait, -- the page's own spr / anim / source; nil uses the def's
						snd = p.snd,
					}
				end
			end
			-- Input scripts are read now, so a typo is reported at load rather than when played.
			for _, f in ipairs({'demoscript', 'dummyscript'}) do
				if lesson[f] ~= '' then
					local frames, why = dojo.f_parseScript(lesson[f])
					if frames == nil then
						warn('"' .. lesson.name .. '" has an unreadable ' .. f .. ' (' .. why .. '); it is ignored.')
						lesson[f] = ''
					else
						lesson[f == 'demoscript' and 'demoframes' or 'dummyframes'] = frames
					end
				end
			end
			if #lesson.steps == 0 then
				warn('"' .. lesson.name .. '" has no steps and is skipped.')
			else
				names[lesson.name] = (names[lesson.name] or 0) + 1
				lesson.key = lesson.name
				if names[lesson.name] > 1 then
					lesson.key = lesson.name .. ' #' .. names[lesson.name]
				end
				lesson.track = track
				lesson.file = path:gsub('\\', '/'):lower()
				out.lessons[#out.lessons + 1] = lesson
			end
		end
		section, lesson, ml, steps, pageml = nil, nil, nil, nil, nil
	end

	local lineno = 0
	for line in src:gmatch("([^\r\n]*)\r?\n?") do
		lineno = lineno + 1
		line = line:gsub('%s*;.*$', '')
		local head = line:match('^%s*%[(.-)%]%s*$')
		if head ~= nil then
			closeSection()
			local kind, name = head:match('^%s*([^,]-)%s*,%s*(.-)%s*$')
			if kind == nil then
				kind, name = head:match('^%s*(.-)%s*$'), ''
			end
			kind = kind:lower()
			ml, steps, pageml = {}, {}, {}
			if kind == 'lesson' or kind == 'trialdef' then
				section = 'lesson'
				if name == '' then
					name = (dojo.profile.id == 'trials' and 'Trial ' or 'Lesson ') .. tostring(#out.lessons + 1)
				end
				lesson = f_newLesson(name)
			elseif kind == 'chapter' then
				section = 'unknown'
				warn('[Chapter] sections are no longer read (line ' .. lineno .. '); a chapter is named by chapter = on its entries.')
			elseif kind == 'tutorial' then
				section = 'unknown'
				warn('[Tutorial] sections are no longer read (line ' .. lineno .. '); gating is set in config.ini [Gating].')
			else
				section = 'unknown'
				warn('unknown section [' .. head .. '] on line ' .. lineno .. '; its keys are ignored.')
			end
		elseif line:find('=') then
			local key = line:match('^%s*(.-)%s*=') :lower()
			local raw = line:match('=%s*(.-)%s*$') or ''
			local val = raw:lower()
			-- Short keys (hint, step.1.stateno) are expanded to their prefixed form.
			local written = key
			key = key:gsub('^trialstep%.', 'lessonstep.'):gsub('^trial%.', 'lesson.'):gsub('^step%.', 'lessonstep.')
			if section == 'lesson' and not key:find('^lesson%.') and not key:find('^lessonstep%.') then
				key = 'lesson.' .. key
			end
			if section == 'lesson' then
				local sn, field = key:match('^lessonstep%.(%d+)%.(.+)$')
				local pn, pfield = key:match('^lesson%.page%.(%d+)%.(.+)$')
				if sn ~= nil then
					sn = tonumber(sn)
					steps[sn] = steps[sn] or {step = f_newStep(), text = {}}
					local s = steps[sn]
					local step = s.step
					local tsuffix = field == 'text' and '' or field:match('^text%.(%a%a%a?)$')
					if tsuffix ~= nil then
						s.text[tsuffix] = raw
					elseif raw:gsub('%s+', '') == '' then
						-- declared but empty: leave the default
					elseif field == 'glyphs' then
						step.glyphs = raw
					elseif field == 'repeat' then
						local n = tonumber(val)
						if n ~= nil and n >= 1 and n == math.floor(n) then
							step.reps = n
						else
							warn('"' .. lesson.name .. '" has an invalid ' .. written .. ' (' .. val .. '). Expected a whole number, 1 or more.')
						end
					elseif t_stepIdLists[field] then
						-- '1, 2|3' -> {{1}, {2, 3}}
						step[field] = f_split(val, function(id) return f_split(id, tonumber, '|') end)
					elseif t_stepNumLists[field] then
						step[field] = f_split(val, tonumber)
					elseif t_stepBoolLists[field] then
						step[field] = f_split(val, function(b) return f_bool(b, false) end)
					elseif field == 'guard' then
						step.guard = main.f_strsplit(',', (val:gsub('%s+', '')))
						for k, g in ipairs(step.guard) do
							if not t_guardValues[g] then
								warn('"' .. lesson.name .. '" step.' .. sn .. '.guard has an unknown value (' .. g .. '); expected any, high, low or air.')
								step.guard[k] = 'any'
							end
						end
					elseif field == 'validforvarvalpairs' then
						local pairs_ = f_split(val, tonumber)
						step.validforvar, step.validforval = {}, {}
						for k = 1, #pairs_ - 1, 2 do
							step.validforvar[#step.validforvar + 1] = pairs_[k]
							step.validforval[#step.validforval + 1] = pairs_[k + 1]
						end
					else
						warn('unknown key ' .. written .. ' on line ' .. lineno .. '.')
					end
				elseif pn ~= nil then
					pn = tonumber(pn)
					pageml[pn] = pageml[pn] or {title = {}, text = {}, portrait = {}}
					local pg = pageml[pn]
					local f, suffix = pfield:match('^(%a+)%.?(%a*)$')
					if f == 'title' or f == 'text' then
						pg[f][suffix or ''] = raw
					elseif pfield == 'portrait.spr' or pfield == 'snd' then
						-- g,n. -1 turns it off for this page, where the def would otherwise supply one.
						local nums = f_split(val, tonumber)
						if tonumber(nums[1]) ~= nil then
							local v = {nums[1], tonumber(nums[2]) or 0}
							if pfield == 'snd' then pg.snd = v else pg.portrait.spr = v end
						elseif val ~= '' then
							warn('"' .. lesson.name .. '" has an invalid ' .. written .. ' (' .. val .. '). Expected group, number.')
						end
					elseif pfield == 'portrait.anim' then
						if tonumber(val) ~= nil then
							pg.portrait.anim = tonumber(val)
						elseif val ~= '' then
							warn('"' .. lesson.name .. '" has an invalid ' .. written .. ' (' .. val .. '). Expected an action number.')
						end
					elseif pfield == 'portrait.source' then
						local v = val:gsub('"', '')
						if v == 'system' or v == 'char' or v == 'dummy' then
							pg.portrait.source = v
						elseif v ~= '' then
							warn('"' .. lesson.name .. '" has an unknown ' .. written .. ' (' .. v .. '); expected system, char or dummy.')
						end
					else
						warn('unknown key ' .. written .. ' on line ' .. lineno .. '.')
					end
				else
					local base, suffix = key, ''
					if not t_multilingual[key] then
						base, suffix = key:match('^(.-)%.(%a%a%a?)$')
					end
					local f = key:match('^lesson%.(.+)$')
					if base ~= nil and t_multilingual[base] then
						ml[base] = ml[base] or {}
						ml[base][suffix] = raw
					elseif f == nil then
						warn('unknown key ' .. written .. ' on line ' .. lineno .. '.')
					elseif f == 'difficulty' then
						warn('"' .. lesson.name .. '" sets difficulty, which is no longer read; group lessons with chapter = instead.')
					elseif f == 'chapter' then
						-- The chapter id: the name folded to a dojo.def key (menu.item.<id>).
						local id = raw:lower():gsub('[^%w]+', '_'):gsub('^_+', ''):gsub('_+$', '')
						if id ~= '' and t_reservedCats[id] then
							id = id .. '_'
						end
						lesson.chapter = id
						if lesson.chapter ~= '' and dojo.chapterNames[lesson.chapter] == nil then
							dojo.chapterNames[lesson.chapter] = raw
						end
					elseif f == 'showforchars' or f == 'chars' then -- chars: the old name
						lesson.showforchars = {}
						for _, c in ipairs(main.f_strsplit(',', val)) do
							c = c:gsub('\\', '/'):match('^%s*(.-)%s*$')
							if c ~= '' then lesson.showforchars[c] = true end
						end
					elseif f == 'playerchar' then
						-- Game-wide lessons only: in a character's file P1 is that character already.
						if track ~= 'system' then
							warn('"' .. lesson.name .. '" sets playerchar, which only game-wide lessons take; it is ignored.')
						elseif val ~= '' then
							lesson.playerchar = raw:gsub('\\', '/'):match('^%s*(.-)%s*$')
						end
					elseif f == 'dummychar' then
						-- Game-wide lessons only: only the Game Tutorial can reload the match for it.
						if track ~= 'system' then
							warn('"' .. lesson.name .. '" sets dummychar, which only game-wide lessons take; it is ignored.')
						elseif val ~= '' then
							lesson.dummychar = raw:gsub('\\', '/'):match('^%s*(.-)%s*$')
						end
					elseif f == 'stage' then
						-- Game-wide lessons only: only the Game Tutorial can reload the match for it.
						if track ~= 'system' then
							warn('"' .. lesson.name .. '" sets stage, which only game-wide lessons take; it is ignored.')
						elseif val ~= '' then
							lesson.stage = raw:gsub('\\', '/'):match('^%s*(.-)%s*$')
						end
					elseif f == 'dummymode' then
						lesson.dummymode = val
					elseif f == 'guardmode' then
						lesson.guardmode = val
						if dojo.t_guardMode[val] == nil then
							warn('"' .. lesson.name .. '" has an unknown guardmode (' .. val .. '); expected none, auto, afterhit or random.')
						end
					elseif f == 'dummybuttonjam' then
						lesson.buttonjam = val
					elseif t_lessonCounts[f] then
						local n = tonumber(val)
						if n ~= nil and n >= 0 and n == math.floor(n) then
							lesson[t_lessonCounts[f]] = n
						elseif val ~= '' then
							warn('"' .. lesson.name .. '" has an invalid ' .. f .. ' (' .. val .. '). Expected a whole number, 0 or more.')
						end
					elseif f == 'playerlife' then
						lesson.p1life = tonumber(val)
					elseif f == 'dummylife' then
						lesson.p2life = tonumber(val)
					elseif f == 'playerposoffset' or f == 'dummyposoffset' then
						if val:gsub('%s+', '') ~= '' then
							lesson[f] = f_split(val, tonumber)
						end
					elseif f == 'playerpos' or f == 'dummypos' then
						lesson[f] = val
					elseif f == 'showforvarvalpairs' or f == 'showvarvalpairs' then
						local temp = main.f_strsplit(',', (val:gsub('%s+', '')))
						lesson.showforvar = {}
						lesson.showforval = {}
						for k = 1, #temp - 1, 2 do
							lesson.showforvar[#lesson.showforvar + 1] = tonumber(temp[k])
							lesson.showforval[#lesson.showforval + 1] = f_split(temp[k + 1], tonumber, '|')
						end
					elseif f == 'demoscript' or f == 'dummyscript' then
						lesson[f] = raw
					elseif f == 'dummyscriptloop' then
						lesson.dummyscriptloop = f_bool(val, false)
					elseif f == 'stickysteps' then
						lesson.stickysteps = f_bool(val, false)
					else
						warn('unknown key ' .. written .. ' on line ' .. lineno .. '.')
					end
				end
			end
		end
	end
	closeSection()
	-- [Gating]: a listed source that isn't off locks each entry until the one before it is cleared.
	local gv = dojo.ini.Gating[track == 'system' and 'SystemTutorial'
		or (dojo.profile.id == 'trials' and 'Trials' or 'CharacterGuides')]
	local gated = f_bool(gv, gv ~= nil)
	for _, l in ipairs(out.lessons) do
		l.gated = gated
	end
	return out
end

--;---------- Which lessons a character is offered ----------
-- The track's lessons for charData (nil: Game Tutorial), system first, as copies; anyOnly: whether any.
local t_demoOnlyWarned = {}
function dojo.f_lessonsFor(charData, anyOnly)
	-- Names showforchars can match, lowercase: name, def path, folder, def name, chars/ path, select entry.
	local names = {}
	if type(charData) == 'table' then
		if type(charData.name) == 'string' then names[charData.name:lower()] = true end
		if type(charData.def) == 'string' then
			local def = charData.def:gsub('\\', '/'):lower()
			names[def] = true
			for _, pat in ipairs({'([^/]+)/[^/]*$', '([^/]+)%.def$', '^chars/(.*)$'}) do
				local n = def:match(pat)
				if n ~= nil then names[n] = true end
			end
		end
		if type(charData.char) == 'string' then names[charData.char:gsub('\\', '/'):lower()] = true end
	end
	local cands = {}
	if dojo.profile.system then
		for _, l in ipairs(dojo.systemLessons) do
			local admitted = l.showforchars == nil
			for n in pairs(l.showforchars ~= nil and names or {}) do
				if l.showforchars[n] then
					admitted = true
					break
				end
			end
			if (dojo.track == 'game' and l.showforchars == nil)
				or (dojo.track == 'chars' and l.showforchars ~= nil and admitted)
				or (dojo.track ~= 'game' and dojo.track ~= 'chars' and type(charData) == 'table' and admitted) then
				cands[#cands + 1] = l
			end
		end
	end
	local own = dojo.track ~= 'game' and type(charData) == 'table' and charData[dojo.profile.dataField] or nil
	for _, l in ipairs(type(own) == 'table' and own or {}) do
		cands[#cands + 1] = l
	end
	local out = {}
	for _, l in ipairs(cands) do
		if dojo.demoOnly and l.demoscript == '' then
			if not t_demoOnlyWarned[l] then
				t_demoOnlyWarned[l] = true
				print('Dojo: "' .. tostring(l.name) .. '" has no demoscript, so demonstrations-only leaves it out.')
			end
		elseif anyOnly then
			return true
		else
			local copy = main.f_tableCopy(l)
			-- Demo first (tutorials only) when its kind, Game Tutorial or Character Guides, isn't off; only
			-- counts as first where demonstrations-only isn't in force (a Combined Tutorial with one only).
			copy.demofirst = dojo.profile.system and dojo.t_demonstrations[(l.track == 'system' and l.showforchars == nil) and 'game' or 'chars'] ~= 'off'
			out[#out + 1] = copy
		end
	end
	if anyOnly then
		return false
	end
	return out
end

-- Game Tutorial cast: P1, P2 and stage from the lesson, else config, else the picks (P2 mirrors P1).
function dojo.f_gameCast(lesson)
	local p1 = lesson ~= nil and lesson.playerref or dojo.playerRef or dojo.pickedRef
	local p2 = lesson ~= nil and lesson.dummyref or dojo.dummyRef or dojo.p2PickedRef or p1
	return p1, p2, lesson ~= nil and lesson.stageref or nil
end

--;========== Entering a mode: main menu, select screen, Game Tutorial ==========
-- Resolve a config/lesson character into the roster; nil when blank or unloadable.
local function f_charRefFor(path, what)
	if path == nil or path == '' then
		return nil
	end
	local key = path:lower()
	if main.t_charDef[key] == nil then
		main.f_addChar(path .. ', order = 0, ordersurvival = 0, exclude = 1', true, false)
	end
	if main.t_charDef[key] == nil then
		print('Dojo: ' .. what .. ' (' .. path .. ') could not be loaded.')
	end
	return main.t_charDef[key]
end

-- Resolve a lesson stage into a stage ref; nil when blank or unloadable.
local function f_stageRefFor(path, what)
	if path == nil or path == '' then
		return nil
	end
	local ref = main.t_stageDef[path:lower()]
	if ref == nil then
		ref = main.f_addStage(path)
	end
	if ref == nil then
		print('Dojo: ' .. what .. ' (' .. path .. ') could not be loaded.')
	end
	return ref
end

-- Enter a track: put its profile in force and set up an endless one-character match against a dummy.
local function f_enterTrack(track)
	local tr = dojo.t_tracks[track]
	dojo.f_useProfile(dojo.t_profiles[tr.profile])
	local p = dojo.profile
	dojo.track = track
	-- Demonstrations-only: the track's kind is only; the Combined Tutorial mixes both, so needs both.
	local demos = dojo.t_demonstrations
	dojo.demoOnly = demos[track] == 'only' or (track == 'combined' and demos.game == 'only' and demos.chars == 'only')
	dojo.gameStage = nil
	main.motif.dialogue = false
	main.roundTime = -1
	if p.stagePath == '' then
		main.stageMenu = true
	end
	main.teamMenu[1].ratio = false
	main.teamMenu[1].simul = false
	main.teamMenu[1].single = true
	main.teamMenu[1].tag = false
	main.teamMenu[1].turns = false
	main.teamMenu[2].single = true
	main.matchWins.draw = {0, 0}
	main.matchWins.simul = {0, 0}
	main.matchWins.single = {0, 0}
	main.matchWins.tag = {0, 0}
	-- Select screen title: the track's itemname, its legacy one, the profile's, then its label.
	local titles = motif.select_info.title.text or {}
	local title = p.label
	for _, k in ipairs({tr.itemname, tr.legacy or tr.itemname, p.title}) do
		if type(titles[k]) == 'string' and titles[k] ~= '' then
			title = titles[k]
			break
		end
	end
	textImgSetText(motif.select_info.title.TextSpriteData, title)
	remapInput(1, getLastInputController())
	remapInput(getLastInputController(), 1)
	setGameMode(p.gamemode)
	setHomeTeam(1)
	if track == 'game' then
		-- Load every forced P1, P2 and stage once; one that fails is not retried.
		dojo.playerRef = f_charRefFor(p.playerCharPath, 'TutorialPlayerChar')
		if dojo.playerRef == nil then
			p.playerCharPath = ''
		end
		for _, l in ipairs(dojo.systemLessons) do
			if l.playerchar ~= nil and l.playerref == nil and not l.playercharFailed then
				l.playerref = f_charRefFor(l.playerchar, 'playerchar of "' .. l.name .. '"')
				l.playercharFailed = l.playerref == nil
			end
			if l.dummychar ~= nil and l.dummyref == nil and not l.dummycharFailed then
				l.dummyref = f_charRefFor(l.dummychar, 'dummychar of "' .. l.name .. '"')
				l.dummycharFailed = l.dummyref == nil
			end
			if l.stage ~= nil and l.stageref == nil and not l.stageFailed then
				l.stageref = f_stageRefFor(l.stage, 'stage of "' .. l.name .. '"')
				l.stageFailed = l.stageref == nil
			end
		end
		main.selectMenu[1] = dojo.playerRef == nil
		main.luaPath = modulePath .. 'gametutorial.lua'
	end
	dojo.dummyRef = f_charRefFor(p.dummyPath, p.dummyKey)
	if track ~= 'game' or main.selectMenu[1] then
		if dojo.dummyRef ~= nil then
			main.forceChar[2] = {dojo.dummyRef}
		end
		main.selectMenu[2] = true
	else
		main.selectMenu[2] = false
		-- No select screen means no stage select; a blank TutorialStage is the engine's pick.
		main.stageMenu = false
	end
	hook.run("main.t_itemname")
	return start.f_selectMode
end

--;---------- Select screen ----------
dojo.selectScreenPalMod = 'normal'

-- Gray out select-screen portraits with no lessons on this track.
function dojo.f_selectScreen()
	local want = dojo.f_inMode() and dojo.track or 'normal'
	if want == dojo.selectScreenPalMod then
		return
	end
	dojo.selectScreenPalMod = want
	local tm = dojo.ui
	local dark = {
		time = -1,
		add = tm.selscreenpalfx.add,
		mul = tm.selscreenpalfx.mul,
		sinadd = tm.selscreenpalfx.sinadd,
		invertall = tm.selscreenpalfx.invertall,
		color = tm.selscreenpalfx.color,
	}
	local normal = {time = -1, add = {0,0,0}, mul = {256,256,256}, sinadd = {0,0,0}, invertall = 0, color = 256}
	for row = 1, motif.select_info.rows do
		for col = 1, motif.select_info.columns do
			local cellIndex = (row - 1) * motif.select_info.columns + col
			local t = start.t_grid[row][col]
			if t.skip ~= 1 then
				local charData = start.f_selGrid(cellIndex)
				-- The random cell is left as the screenpack draws it.
				if charData and charData.char_ref ~= nil and charData.hidden == 0 and charData.char ~= 'randomselect' then
					-- Touch only cells whose state changes, so others keep their own palfx.
					local grayed = want ~= 'normal' and not dojo.f_lessonsFor(charData, true)
					if grayed ~= (charData.dojoGrayed == true) then
						charData.dojoGrayed = grayed
						animSetPalFX(charData.cell_data, grayed and dark or normal)
						animUpdate(charData.cell_data)
					end
				end
			end
		end
	end
end

-- Hand TrialsStage / TutorialStage (or a Game Tutorial lesson's stage) over as the assigned stage.
local f_setStageOrig = start.f_setStage
function start.f_setStage(num, assigned)
	if dojo.f_inMode() and dojo.track == 'game' and dojo.gameStage ~= nil then
		selectStage(dojo.gameStage)
		return dojo.gameStage
	end
	if dojo.f_inMode() and dojo.profile.stagePath ~= '' and not main.stageMenu then
		local ref = f_stageRefFor(dojo.profile.stagePath, dojo.profile.stageKey)
		if ref ~= nil then
			return f_setStageOrig(ref, true)
		end
		-- Not tried again this session: the default stage stands in.
		dojo.profile.stagePath = ''
	end
	return f_setStageOrig(num, assigned)
end

-- The dummy is never a CPU, even before the fight: some characters (sf3_ken) latch their AI on from one such frame.
local f_remapAIOrig = start.f_remapAI
function start.f_remapAI(...)
	f_remapAIOrig(...)
	if dojo.f_inMode() then
		setCom(2, 0)
	end
end

-- A cancelled pre-fight list passes as a VS cancel, so picks are restored.
local f_selectVersusOrig = start.f_selectVersus
function start.f_selectVersus(...)
	if dojo.backToSelect then
		dojo.backToSelect = false
		return false
	end
	return f_selectVersusOrig(...)
end

--;---------- Game Tutorial ----------
-- Game Tutorial loop: lesson list, match, repeat.
function dojo.f_gameTutorialRun()
	local selectShown = main.selectMenu[1] or main.selectMenu[2]
	-- launchFight overwrites t_selected, so keep the select screen's picks.
	dojo.pickedRef = start.p[1].t_selected[1] ~= nil and start.p[1].t_selected[1].ref or nil
	dojo.p2PickedRef = nil
	if main.selectMenu[2] and main.forceChar[2] == nil and start.p[2].t_selected[1] ~= nil then
		dojo.p2PickedRef = start.p[2].t_selected[1].ref
	end
	dojo.relaunchLesson = nil
	local sec = dojo.f_pauseSec()
	local lessons = dojo.f_lessonsFor(nil)
	if #lessons == 0 or sec == nil then
		print('Dojo: the Game Tutorial has no game-wide lessons to offer; see SystemTutorial in config.ini.')
		setMatchNo(-1)
		return
	end
	while true do
		local name = dojo.relaunchLesson
		dojo.relaunchLesson = nil
		if name == nil then
			bgReset(motif.selectbgdef.BGDef)
			playBgm({source = "motif.select", interrupt = true})
			-- Fresh copies each time round, so the list shows what the last match cleared.
			lessons = dojo.f_lessonsFor(nil)
			name = dojo.f_lessonListLoop(lessons, dojo.pickedRef, sec)
			if name == nil then
				-- Back out: to the select screen when there was one, to the main menu otherwise.
				if not selectShown then
					setMatchNo(-1)
				end
				return
			end
		end
		local lesson = nil
		for _, l in ipairs(lessons) do
			if l.name == name then
				lesson = l
				break
			end
		end
		local p1, p2, stage = dojo.f_gameCast(lesson)
		if p1 == nil then
			print('Dojo: no character to play "' .. tostring(name) .. '" with; set TutorialPlayerChar in config.ini.')
			setMatchNo(-1)
			return
		end
		dojo.gameP1, dojo.gameP2, dojo.gameStage = p1, p2, stage
		dojo.pendingLesson = name
		-- launchFight replaces P1's selection when given p1char, but adds p2char to P2's.
		start.p[2].t_selected = {}
		start.p[2].t_selTemp = {}
		launchFight{
			p1char = {start.f_getCharData(p1).char},
			p2char = {start.f_getCharData(p2).char},
		}
		if dojo.relaunchLesson == nil then
			-- Leave on exit or with a select screen; otherwise Character Change returns to the list.
			if matchNo() == -1 or selectShown then
				return
			end
		end
	end
end

--;========== Match ==========
-- dojo.f_matchLoop (end of section) runs one frame, calling the phases above it.

-- Whether P1's character has lessons on this track; settled at round start.
local lessonsExist = false

-- dummymode, buttonjam and guardmode as dojo.zss map values (see its legend).
dojo.t_dummyMode = {stand = 0, crouch = 1, jump = 2, wjump = 3, fjump = 4, bjump = 5, fwjump = 6, bwjump = 7}
dojo.t_buttonJam = {none = 0, a = 1, b = 2, c = 3, x = 4, y = 5, z = 6, start = 7, d = 8, w = 9}
dojo.t_guardMode = {none = 0, afterhit = 1, auto = 2, all = 2, random = 3}
-- dummypos values as _iksys_dojoDistance values.
dojo.t_dummyDistance = {close = 1, medium = 2, far = 3}
-- lesson.dummymode values that count as the dummy acting, for the distance keeping.
dojo.t_jumpModes = {jump = true, wjump = true, fjump = true, bjump = true, fwjump = true, bwjump = true}
-- Default lesson.dummybuttondelay: the button jam's usual gap.
dojo.buttonJamDelayDefault = 11
-- In jump modes it counts from takeoff: attack as soon as the dummy leaves the ground.
dojo.buttonJamAirDelayDefault = 0
-- Default lesson.dummyjumpdelay: jump again on landing.
dojo.jumpDelayDefault = 0
-- Guard-hit states from common1 (stand, crouch, air); entering one is a block.
dojo.t_guardStates = {[150] = 'high', [151] = 'high', [152] = 'low', [153] = 'low', [154] = 'air', [155] = 'air'}

-- Lay a step's glyphs out for both layouts: tokenize, then each glyph's scale, width and offsets.
local function f_layoutGlyphs(step)
	local ui = dojo.ui
	-- Wrap glyph names in <>, longest first; &, < and > are escaped inside tags.
	local line = step.glyphs
	for name in main.f_sortKeys(motif.glyphs, function(t, a, b) return string.len(a) > string.len(b) end) do
		local s = line
		line = s:gsub('()' .. main.f_escapePattern(name), function(pos)
			-- Inside a tag already; leave it to avoid nested replacements.
			if pos > 1 and s:sub(pos - 1, pos - 1) == '<' then
				return name
			end
			local escaped = name:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;')
			return '<' .. escaped .. '>'
		end)
	end
	line = line:gsub('%s+$', '')
	-- Tab-separated runs: align -1 appends each run reversed, otherwise writes from the first slot.
	for run in line:gmatch('(\t*[^\t]+)') do
		local names = {}
		for _, name in (run .. '<#>'):gmatch('(.-)<([^<>%s]+)>') do
			name = name:gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&amp;', '&')
			-- <#rrggbb>, </> and <#> are markup, not glyphs.
			if not name:match('^#[A-Za-z0-9]+$') and not name:match('^/$') and not name:match('^#$') then
				names[#names + 1] = name
			end
		end
		for _, layout in ipairs({'vertical', 'horizontal'}) do
			local gl = step.glyphline[layout]
			local reversed = ui.glyphs[layout].align == -1
			for m = 1, #names do
				local n = reversed and #gl.glyph + 1 or m
				gl.glyph[n] = reversed and names[#names + 1 - m] or names[m]
				gl.width[n], gl.alignOffset[n], gl.lengthOffset[n], gl.scale[n] = 0, 0, 0, {1, 1}
			end
		end
	end
	for _, layout in ipairs({'vertical', 'horizontal'}) do
		local gl, g = step.glyphline[layout], ui.glyphs[layout]
		-- scalewithtext: vertical glyphs match the step text font's height, when the font gives it.
		local fontDef = nil
		local fnt = ui.currentstep.vertical.text.font[1]
		if layout == 'vertical' and f_bool(g.scalewithtext, false) and fnt ~= nil and fnt ~= -1 and motif.Fnt[fnt] ~= nil then
			fontDef = fontGetDef(motif.Fnt[fnt])
		end
		local alignOffset, lengthOffset = 0, 0
		for m = 1, #gl.glyph do
			local mg = motif.glyphs[gl.glyph[m]]
			if mg ~= nil then
				if g.align == 0 then
					alignOffset = g.offset[1] * 0.5
				elseif g.align == -1 then
					alignOffset = g.offset[1] - mg.Size[1] * g.scale[1]
				end
				gl.alignOffset[m] = alignOffset
				local sx, sy = g.scale[1], g.scale[2]
				if fontDef ~= nil then
					sy = fontDef.Size[2] * ui.currentstep.vertical.text.scale[2] / mg.Size[2]
					sx = sy
				end
				gl.scale[m] = {sx, sy}
				gl.width[m] = math.floor(mg.Size[1] * sx + g.spacing[1])
				if g.align == 1 then
					lengthOffset = lengthOffset + gl.width[m]
				elseif g.align == -1 then
					lengthOffset = lengthOffset - gl.width[m]
				else
					lengthOffset = lengthOffset + gl.width[m] / 2
				end
				gl.lengthOffset[m] = lengthOffset
			end
		end
	end
end

-- First fight frame: build dojo.data from P1's lessons, lay glyphs out, set up banner, fade and lists.
function dojo.f_buildMatch()
	local opts = dojo.profile.opts
	local d = {
		wasPaused = false,
		autoadvance = tostring(opts.Advancement or 'autoadvance'):lower() == 'autoadvance',
		active = false,
		allclear = false,
		currentlesson = 1,
		successlesson = nil,
		currentlessonstep = 1,
		currentlessonmicrostep = 1,
		validfortickcount = 0,
		comboCounter = 0,
		-- No-hit steps key off state entries; nohitinstance stops reuse.
		stateinstance = 0,
		laststateno = nil,
		laststatetime = nil,
		nohitinstance = nil,
		projsource = {},
		starttick = roundTime(),
		elapsedtime = 0,
		runValid = false,
		-- Whether any lesson is var-gated, so the list can't show before the fight.
		varGated = false,
		-- System lessons this character is admitted to, then its own (fresh copies).
		lessons = dojo.f_lessonsFor(start.f_getCharData(start.p[1].t_selected[1].ref)),
		bgelemdata = {vertical = {}, horizontal = {}},
		displaytimers = {
			totaltimer = opts.TotalTimer ~= false,
			lessontimer = opts[dojo.profile.timerKey] ~= false,
		},
	}
	dojo.data = d
	-- Step background sprite sizes, for measuring horizontal rows.
	for _, v in ipairs({'vertical', 'horizontal'}) do
		for _, k in ipairs({'currentstep', 'upcomingstep', 'completedstep'}) do
			local bg = dojo.ui[k][v].bg
			d.bgelemdata[v][k .. '_bgsize'] = animGetSpriteInfo(f_anim(bg))
			if v == 'horizontal' then
				d.bgelemdata[v][k .. '_bgtailwidth'] = animGetSpriteInfo(f_anim(bg.tail))
				d.bgelemdata[v][k .. '_bgheadwidth'] = animGetSpriteInfo(f_anim(bg.head))
			end
		end
	end
	-- Drop lessons whose showforvarvalpairs P1 doesn't meet.
	for i = #d.lessons, 1, -1 do
		local l = d.lessons[i]
		if l.showforvar[1] ~= nil then
			d.varGated = true
			player(1)
			local met = 0
			for ii = 1, #l.showforvar do
				for iii = 1, #l.showforval[ii] do
					if var(l.showforvar[ii]) == l.showforval[ii][iii] then
						met = met + 1
					end
				end
			end
			if met ~= #l.showforvar then
				table.remove(d.lessons, i)
			end
		end
	end
	for _, l in ipairs(d.lessons) do
		for _, step in ipairs(l.steps) do
			f_layoutGlyphs(step)
		end
	end
	-- Banner and fade countdowns; allclear is the All Clear banner's length; placed (set by a
	-- finished fade) is the lesson whose start positions the pair were last put in.
	dojo.draw = {
		success = 0,
		fade = 0,
		fadein = 0,
		fadeout = 0,
		fadetriggered = false,
		allclear = math.max(animGetLength(f_anim(dojo.ui.allclear.front)), animGetLength(f_anim(dojo.ui.allclear.bg)), dojo.ui.allclear.text.displaytime),
	}

	-- One item list backs the match-load list and the pause Lesson List.
	dojo.selectFilter = 'all'
	-- The engine builds one pause menu per [<Gamemode> Pause Menu] section.
	local p = dojo.profile
	p.rootNode = type(menu) == 'table' and menu[p.gamemode] or nil
	local sub = nil
	local stack = {p.rootNode}
	while #stack > 0 do
		local node = table.remove(stack)
		if type(node) == 'table' and type(node.submenu) == 'table' then
			if type(node.submenu.tutoriallist) == 'table' and type(node.submenu.tutoriallist.items) == 'table' then
				sub = node.submenu.tutoriallist
				break
			end
			for _, child in pairs(node.submenu) do
				stack[#stack + 1] = child
			end
		end
	end
	p.listNode = sub
	if sub ~= nil then
		-- Remember what the section itself declared, so round start can put it all back.
		if p.listTail == nil then
			p.listTail = sub.items
		end
		if p.listLoop == nil then
			p.listLoop = sub.loop
		end
		sub.items = dojo.f_buildSelectItems()
		sub.item = dojo.f_firstUncleared(sub.items)
		sub.first = 1
		-- The Lesson List runs our select loop in place of its own.
		sub.loop = function()
			dojo.f_selectLoop(sub, false)
		end
	end
	if p.rootNode ~= nil and p.rootItems == nil then
		p.rootItems = p.rootNode.items
	end
	dojo.select = {
		items = sub ~= nil and sub.items or dojo.f_buildSelectItems(),
		item = 1,
		first = 1,
		open = false,
	}
	dojo.select.item = dojo.f_firstUncleared(dojo.select.items)
end

-- Start the current lesson (life, dummy, scripts, pages); true when its pages opened.
local function f_beginLesson()
	local d = dojo.data
	local index = d.currentlesson
	local lesson = d.lessons[index]
	-- A take's countdown holds the lesson, so the dummy starts as it ends.
	if dojo.rec ~= nil and dojo.rec.left > 0 then
		return false
	end
	-- A demo waits for both characters to stand, or demoSettleMax frames.
	local dm = dojo.demo
	if dm ~= nil and dm.phase == 'waiting' and dm.wait < dojo.demoSettleMax then
		player(2)
		local idle = stateNo() == 0
		player(1)
		if not (idle and stateNo() == 0) then
			return false
		end
	end
	-- Life: the lesson's p1life / p2life, else full.
	player(2)
	setAILevel(0)
	for _, side in ipairs({{2, 'p2life'}, {1, 'p1life'}}) do
		player(side[1])
		local life = lesson ~= nil and lesson[side[2]] or 0
		if life > 0 then
			mapSet('_iksys_dojoSetLife', life)
			setLife(life)
		elseif lesson == nil or map('_iksys_dojoSetLife') < lifeMax() then
			mapSet('_iksys_dojoSetLife', lifeMax())
			setLife(lifeMax())
		end
	end
	player(2)
	mapSet('_iksys_dojoDummyControl', 0)
	if not d.allclear and not lesson.active then
		local mode = dojo.t_dummyMode[lesson.dummymode]
		if mode ~= nil then
			mapSet('_iksys_dojoDummyMode', mode)
		end
		mapSet('_iksys_dojoGuardMode', dojo.t_guardMode[lesson.guardmode] or 0)
		local jam = dojo.t_buttonJam[lesson.buttonjam]
		if jam ~= nil then
			mapSet('_iksys_dojoButtonJam', jam)
		end
		-- Fresh timers, so the dummy's actions run the same every time.
		local jamDelay = lesson.buttondelay or (dojo.t_jumpModes[lesson.dummymode] and dojo.buttonJamAirDelayDefault or dojo.buttonJamDelayDefault)
		mapSet('_iksys_dojoButtonJamInterval', jamDelay)
		mapSet('_iksys_dojoButtonJamDelay', jamDelay)
		mapSet('_iksys_dojoAirJamState', 0)
		-- Frames the dummy stays on the ground between jumps in the jump dummy modes.
		mapSet('_iksys_dojoJumpInterval', lesson.jumpdelay or dojo.jumpDelayDefault)
		mapSet('_iksys_dojoJumpDelay', 0)
		mapSet('_iksys_dojoJumpHold', 0)
		-- Acting dummies walk back to their dummypos distance first.
		local acts = dojo.t_jumpModes[lesson.dummymode] or (lesson.buttonjam ~= nil and lesson.buttonjam ~= 'none')
		mapSet('_iksys_dojoDistance', acts and (dojo.t_dummyDistance[lesson.dummypos] or 0) or 0)
		mapSet('_iksys_dojoDirection', 0)
		lesson.active = true
	end
	player(1)
	d.active = true
	-- Demonstrations-only: whether the pair have moved since the lesson was entered.
	d.demoOnlyPlayed = dojo.demo ~= nil
	if dojo.demoOnly and dojo.demo == nil then
		-- Demonstrations-only: the pair wait where the fade put them; the demo sets the lesson up again.
		dojo.f_dummyIdle(true)
		lesson.active = false
	else
		dojo.f_stopScript(2)
		if dojo.rec ~= nil and dojo.rec.pn == 2 then
			-- A dummy take: the author drives the dummy, so no script or moves of its own.
			dojo.f_dummyIdle()
		elseif lesson ~= nil and lesson.dummyscript ~= '' then
			if lesson.dummyframes == nil then
				local frames, why = dojo.f_parseScript(lesson.dummyscript)
				if frames == nil then
					print('Dojo: "' .. lesson.name .. '" has an unreadable dummyscript (' .. why .. ').')
					lesson.dummyscript = ''
				end
				lesson.dummyframes = frames
			end
			if lesson.dummyframes ~= nil then
				dojo.f_dummyIdle()
				-- A looping script with a dummypos distance acts from that distance.
				local distance = lesson.dummyscriptloop and dojo.t_dummyDistance[lesson.dummypos] or nil
				dojo.f_startScript(2, lesson.dummyframes, lesson.dummyscriptloop, lesson.dummyscriptdelay, distance)
			end
		end
	end
	-- A waiting demo's script starts on this frame too, so the two always line up.
	dm = dojo.demo
	if dm ~= nil and dm.phase == 'waiting' then
		dojo.f_startScript(1, d.lessons[dm.lesson].demoframes, false, 0)
		dm.phase = 'playing'
	end
	-- A new lesson shows its pages first (not in a speedrun or demo); nothing else shows until they close.
	return lesson ~= nil and not lesson.pagesSeen and not dojo.f_speedrunEnabled() and dojo.demo == nil
		and dojo.f_openPages(index)
end

-- Draw the HUD around lesson ct's steps; a demo hides the counter, clocks and reset reminder.
local function f_drawHUD(ct)
	local d, ui = dojo.data, dojo.ui
	local lesson = d.lessons[ct]
	local demoHud = dojo.demo ~= nil
	if not demoHud then
		f_drawText(ui.counter, (ui.counter.text:gsub('%%s', tostring(ct)):gsub('%%t', tostring(#d.lessons))))
	end
	if (lesson.reps or 1) > 1 then
		local rep = ui.repcounter
		f_drawText(rep.text, (rep.text.text:gsub('%%s', tostring(lesson.repsdone or 0)):gsub('%%t', tostring(lesson.reps))),
			rep.pos[1], rep.pos[2])
	end
	local dm, dp = ui.demo, ui.demoprompt
	if dojo.rec ~= nil and dojo.rec.left > 0 then
		local rc = ui.recordcountdown
		f_drawText(rc.text, (rc.text.text:gsub('%%s', tostring(math.ceil(dojo.rec.left / 60)))), rc.pos[1], rc.pos[2])
	elseif dojo.rec ~= nil then
		local r, t = ui.record, ui.record.text
		local label
		if dojo.rec.phase == 'recording' then
			label = (dojo.rec.pn == 2 and t.dummy or t.text):gsub('%%s', tostring(#dojo.rec.frames))
		else
			label = dojo.rec.pn == 2 and t.dummywait or t.wait
		end
		f_drawAnim(r.bg, r.pos[1], r.pos[2])
		f_drawText(t, label, r.pos[1], r.pos[2])
	elseif dojo.demo ~= nil then
		f_drawAnim(dm.bg, dm.pos[1], dm.pos[2])
		f_drawText(dm.text, dm.text.text, dm.pos[1], dm.pos[2])
		if dojo.demoOnly then
			local dop = ui.demoonlyprompt
			f_drawText(dop.text, ct >= #d.lessons and dop.text.last or dop.text.text, dop.pos[1], dop.pos[2])
		end
	elseif lesson.demoscript ~= '' and (lesson.demoafter or 0) > 0 and (lesson.fails or 0) >= lesson.demoafter then
		-- "Watch the demo" is put in front of the player after lesson.demoafter failures.
		f_drawText(dp.text, dp.text.text, dp.pos[1], dp.pos[2])
	end
	local hint = ui.hint
	if lesson.hint ~= '' and dojo.demo == nil and f_bool(dojo.profile.opts.Hints, true) and (lesson.fails or 0) >= (lesson.hintafter or 0) then
		f_drawAnim(hint.bg, hint.pos[1], hint.pos[2])
		f_drawText(hint.text, (hint.text.text:gsub('%%s', (lesson.hint:gsub('%%', '%%%%')))), hint.pos[1], hint.pos[2], 'wrap')
	end
	-- The run's clock and this lesson's.
	if d.displaytimers.totaltimer then
		d.elapsedtime = roundTime() - d.starttick
		if not demoHud then
			f_drawText(ui.totaltimer, (ui.totaltimer.text:gsub('%%s', f_clock(d.elapsedtime))))
		end
	end
	if d.displaytimers.lessontimer then
		lesson.elapsedtime = roundTime() - lesson.starttick
		if not demoHud then
			f_drawText(ui.currenttimer, (ui.currenttimer.text:gsub('%%s', f_clock(lesson.elapsedtime))))
		end
	end
	if ui.reset.enabled and not demoHud then
		f_drawText(ui.reset.text, ui.reset.text.text)
	end
	-- The steps' background, then the lesson title on its own background.
	local layout = ui.layout
	local steps, title = ui.steps[layout], ui.title[layout]
	f_drawAnim(steps.bg, steps.pos[1], steps.pos[2])
	f_drawAnim(title.bg, title.pos[1], title.pos[2])
	f_drawText(title.text, lesson.name, title.pos[1], title.pos[2])
	f_drawAnim(title.front, title.pos[1], title.pos[2])
	-- The textbox, when shown and the lesson has text for it.
	if ui.textbox.visible == true and lesson.textbox ~= '' then
		local tb = ui.textbox
		f_drawRect(tb.overlay, tb.pos[1], tb.pos[2])
		f_drawAnim(tb.bg, tb.pos[1], tb.pos[2])
		f_drawText(tb.title, (tb.title.text:gsub('%%s', tostring(ct)):gsub('%%n', lesson.name)))
		-- The text and portrait sit from the corner of the overlay's window.
		local cx, cy = tb.pos[1] + tb.overlay.window[1], tb.pos[2] + tb.overlay.window[2]
		local str = lesson.textbox
		str = string.format(str, main.f_countSubstring(str, '_'))
		-- Type it out at drawspeed frames per character when the lesson comes up, not on each retry.
		if tb.typing == nil or tb.typing.lesson ~= ct then
			tb.typing = {lesson = ct, ticks = 0}
		end
		local shown
		if tb.text.drawspeed > 0 then
			shown = math.min(#str, math.floor(tb.typing.ticks / tb.text.drawspeed) + 1)
		end
		if not paused() then
			tb.typing.ticks = tb.typing.ticks + 1
		end
		f_drawText(tb.text, str, math.floor(cx), math.floor(cy), 'box', shown)
		-- Portrait: Dojo's sprite (system), P1's (char) or P2's (dummy); cleared at round start.
		local por = tb.portrait
		if por.AnimData == nil then
			f_portraitAnim(por, por.source)
		end
		if por.AnimData ~= nil then
			f_drawAnim(por, cx, cy)
		end
		f_drawAnim(tb.front, tb.pos[1], tb.pos[2])
	end
end

-- Draw lesson ct's steps (cts current) in the layout in force, each in its own state's look.
local function f_drawSteps(ct, cts)
	local d, ui = dojo.data, dojo.ui
	local lesson = d.lessons[ct]
	local layout = ui.layout
	local steps = ui.steps[layout]
	-- The textbox, when it shows, takes room from the steps' window.
	local window = steps.window.withouttextbox
	if ui.textbox.visible == true and lesson.textbox ~= '' then
		window = steps.window.withtextbox
	end
	local windowYrange = window[4] - window[2]
	local startonstep, drawtothisstep = 1, #lesson.steps
	-- Vertical decides scrolling up front; horizontal while measuring glyphs.
	if #lesson.steps * steps.spacing[2] > windowYrange and layout == "vertical" then
		startonstep = math.max(cts - 2, 1)
		if (drawtothisstep - startonstep) * steps.spacing[2] > windowYrange then
			drawtothisstep = math.min(startonstep + math.floor(windowYrange / steps.spacing[2]), #lesson.steps)
		end
	end
	local accwidth, addrow = 0, 0
	-- Where the current step is drawn from; nil while it is scrolled out of the window.
	local curx, cury
	for i = startonstep, drawtothisstep, 1 do
		local tempoffset = {steps.spacing[1] * (i - startonstep), steps.spacing[2] * (i - startonstep)}
		local sub = (i < cts and 'completed') or (i == cts and 'current') or 'upcoming'
		local glyphline = lesson.steps[i].glyphline[layout]
		local bgcomponentposX = 0
		-- Horizontal: where the step's glyphs start, running left to right.
		local glyphx = 0
		if layout == "vertical" then
			-- A fixed-width bg with the step's text and glyphs over it.
			local stepbg = ui[sub .. 'step'].vertical.bg
			if i == cts then
				curx, cury = steps.pos[1] + tempoffset[1], steps.pos[2] + tempoffset[2]
			end
			f_drawAnim(stepbg, steps.pos[1] + tempoffset[1], steps.pos[2] + tempoffset[2], stepbg.palfx)
			f_drawText(ui[sub .. 'step'].vertical.text, lesson.steps[i].text,
				steps.pos[1] + tempoffset[1], steps.pos[2] + tempoffset[2])
		else
			-- Glyphs only, on a body stretched to fit them between a tail and a head.
			local bgsize = {0, 0}
			local bgtailwidth = 0
			local bgheadwidth = 0
			local hbg = ui[sub .. 'step'].horizontal.bg
			local info = d.bgelemdata.horizontal
			-- Budget head and tail at their drawn scale, not raw sprite size.
			if info[sub .. 'step_bgtailwidth'] ~= nil then bgtailwidth = math.floor(info[sub .. 'step_bgtailwidth'].Size[1] * hbg.tail.scale[1]) end
			if info[sub .. 'step_bgheadwidth'] ~= nil then bgheadwidth = math.floor(info[sub .. 'step_bgheadwidth'].Size[1] * hbg.head.scale[1]) end
			if info[sub .. 'step_bgsize'] ~= nil then bgsize = info[sub .. 'step_bgsize'].Size end
			local totalglyphlength = glyphline.lengthOffset[#glyphline.lengthOffset]
			local padding = steps.padding
			local spacing = steps.spacing[1]
			-- accwidth is the x the row has reached, so this is the step's right edge, not a width.
			local rightedge = accwidth + spacing + bgtailwidth + padding + totalglyphlength + padding + bgheadwidth
			-- Only wrap when the row already has something on it.
			if accwidth > 0 and rightedge > window[3] then
				accwidth = 0
				addrow = addrow + 1
			end
			tempoffset[2] = steps.spacing[2] * addrow
			-- Rows start at steps.pos; glyphs.offset is applied once, where glyphs draw.
			local rowy = steps.pos[2] + tempoffset[2]
			if accwidth == 0 then
				bgcomponentposX = steps.pos[1]
			else
				bgcomponentposX = accwidth + spacing
			end
			if i == cts then
				curx, cury = bgcomponentposX, rowy
			end
			-- Tail, body, head: only the body stretches, on x.
			if menu.itemname ~= 'commandlist' then
				f_drawAnim(hbg.tail, bgcomponentposX, rowy, hbg.palfx)
			end
			bgcomponentposX = bgcomponentposX + bgtailwidth
			-- Glyphs run left to right from the body's left padding.
			glyphx = bgcomponentposX + padding
			local bgstretch = hbg.scale[1]
			if bgsize[1] > 0 then bgstretch = (padding + totalglyphlength + padding) / bgsize[1] end
			f_drawAnim(hbg, bgcomponentposX, rowy, hbg.palfx, bgstretch)
			bgcomponentposX = bgcomponentposX + (totalglyphlength + 2 * padding)
			f_drawAnim(hbg.head, bgcomponentposX + glyphline.alignOffset[1], rowy, hbg.palfx)
		end
		local glyphpalfx = ui[sub .. 'step'][layout].glyphs.palfx
		local glyphs = ui.glyphs[layout]
		local gy = steps.pos[2] + glyphs.offset[2] + tempoffset[2]
		for m = 1, #glyphline.glyph, 1 do
			-- One anim per glyph per step category, so palfx doesn't bleed; non-glyph tags have none.
			local g = f_glyphAnim(sub, glyphline.glyph[m])
			if g ~= nil then
				local gx
				if layout == 'vertical' then
					gx = math.floor(steps.pos[1] + glyphs.offset[1] + glyphline.alignOffset[m] + glyphline.lengthOffset[m])
				else
					gx = glyphx + (m > 1 and glyphline.lengthOffset[m - 1] or 0)
				end
				animReset(g)
				animSetPalFX(g, {
					time = 1,
					add = glyphpalfx.add,
					mul = glyphpalfx.mul,
					sinadd = glyphpalfx.sinadd,
					invertall = glyphpalfx.invertall,
					color = glyphpalfx.color
				})
				animSetLocalcoord(g, dojo.vislcx, dojo.mtlcy)
				animSetPos(g, gx, gy)
				animSetScale(g, glyphline.scale[m][1], glyphline.scale[m][2])
				animSetLayerno(g, f_clampLayerno(glyphs.layerno))
				animUpdate(g)
				if menu.itemname ~= 'commandlist' then
					animDraw(g)
				end
			end
		end
		accwidth = bgcomponentposX
	end
	-- The current step's repetitions, at steprepcounter.pos or by the step itself; a demo passes each step on one.
	local step, rep = lesson.steps[cts], ui.steprepcounter
	if dojo.demo == nil and step ~= nil and step.reps > 1 and (curx ~= nil or not rep.showoncurrentstep) then
		local x, y = rep.pos[1], rep.pos[2]
		if rep.showoncurrentstep then
			x, y = curx + rep.offset[1], cury + rep.offset[2]
		end
		f_drawText(rep.text, (rep.text.text:gsub('%%s', tostring(step.repsdone)):gsub('%%t', tostring(step.reps))), x, y)
	end
end

-- One frame of the Success or All Clear banner for lesson index; the next lesson starts when it ends.
local function f_drawSuccess(which, index)
	local d = dojo.data
	player(2)
	mapSet('_iksys_dojoDummyMode', 0)
	mapSet('_iksys_dojoGuardMode', 0)
	mapSet('_iksys_dojoButtonJam', 0)
	mapSet('_iksys_dojoDistance', 0)
	mapSet('_iksys_dojoDirection', 0)
	player(1)
	local banner = dojo.ui[which]
	if not d.lessons[index].complete or (which == 'allclear' and not d.allclear) then
		sndPlay(dojoSnd, banner.snd[1], banner.snd[2])
	end
	-- The banner text is centred on its element's pos rather than its own offset.
	f_drawAnim(banner.bg, banner.pos[1], banner.pos[2])
	f_drawText(banner.text, banner.text.text, banner.pos[1], banner.pos[2], 'exact')
	f_drawAnim(banner.front, banner.pos[1], banner.pos[2])
	dojo.draw[which] = dojo.draw[which] - 1
	d.lessons[index].complete = true
	-- Release only when the banner ends, or the next lesson's dummy settings get wiped.
	if dojo.draw[which] <= 0 then
		d.lessons[index].active = false
		d.active = false
	end
	if not d.autoadvance then
		d.lessons[index].starttick = roundTime()
	end
	if index ~= #d.lessons then
		d.lessons[index + 1].starttick = roundTime()
	end
end

-- Start the fade that puts the pair in place for the lesson.
function dojo.f_startFade()
	dojo.draw.fadein = dojo.ui.fadein.time
	dojo.draw.fadeout = dojo.ui.fadeout.time
	dojo.draw.fade = dojo.draw.fadein + dojo.draw.fadeout
end

-- One frame of the fade: place camera and pair (dummypos, playerpos, offsets), fade out, then in.
local function f_fade()
	local l = dojo.data.lessons[dojo.data.currentlesson]
	local lcx = stageVar("stageinfo.localcoord.x")
	local unit = lcx / 320
	local dummyposx = stageVar("playerinfo.p2startx") / unit
	local dummyposy = stageVar("playerinfo.p2starty") / unit
	local playerposx = stageVar("playerinfo.p1startx") / unit
	local playerposy = stageVar("playerinfo.p1starty") / unit
	local cameraPosX = 0
	local dp, pp = l.dummypos, l.playerpos
	if dp == 'left-corner' or pp == 'left-corner' or dp == 'right-corner' or pp == 'right-corner' then
		-- side: -1 left wall, 1 right; the other stands gap units towards the middle.
		local side = (dp == 'left-corner' or pp == 'left-corner') and -1 or 1
		local corner = side < 0 and 'left-corner' or 'right-corner'
		cameraPosX = stageVar(side < 0 and "camera.boundleft" or "camera.boundright") / unit
		local posx = side * (lcx / 2 - stageVar(side < 0 and "bound.screenleft" or "bound.screenright")) / unit
		local gap = ((dp == 'close' or pp == 'close') and 10) or ((dp == 'far' or pp == 'far') and 260) or 130
		local oppx = posx - side * gap
		if dp == corner then
			dummyposx, playerposx = posx, oppx
		else
			playerposx, dummyposx = posx, oppx
		end
	elseif dp == 'close' or pp == 'close' then
		dummyposx, playerposx = 5, -5
	elseif dp == 'medium' or pp == 'medium' then
		dummyposx, playerposx = 65, -65
	elseif dp == 'far' or pp == 'far' then
		dummyposx, playerposx = 130, -130
	end
	mapSet('_iksys_dojoCameraPosX', cameraPosX)
	mapSet('_iksys_dojoDummyPosX', dummyposx + (l.dummyposoffset[1] or 0))
	mapSet('_iksys_dojoDummyPosY', dummyposy + (l.dummyposoffset[2] or 0))
	mapSet('_iksys_dojoPlayerPosX', playerposx + (l.playerposoffset[1] or 0))
	mapSet('_iksys_dojoPlayerPosY', playerposy + (l.playerposoffset[2] or 0))
	if dojo.draw.fadeout > 0 then
		if not fadeActive() then
			local f = dojo.ui.fadeout
			fadeOutInit(fadeNew({time = dojo.draw.fadeout, color = {f.col[1], f.col[2], f.col[3]}, anim = f.anim}))
		end
		dojo.draw.fadeout = dojo.draw.fadeout - 1
	elseif dojo.draw.fadein > 0 then
		if not fadeActive() then
			mapSet('_iksys_dojoReposition', 1)
			local f = dojo.ui.fadein
			fadeInInit(fadeNew({time = dojo.draw.fadein, color = {f.col[1], f.col[2], f.col[3]}, anim = f.anim}))
		end
		dojo.draw.fadein = dojo.draw.fadein - 1
	end
	dojo.draw.fade = dojo.draw.fade - 1
	if dojo.draw.fade == 0 then
		mapSet('_iksys_dojoCameraReset', 1)
		dojo.draw.placed = dojo.data.currentlesson
	end
end

-- Zero a step's hits.
local function f_clearStepHits(step)
	for k = 1, step.numofmicrosteps do
		step.stephitscount[k] = 0
		step.comboCountonstep[k] = 0
	end
end

-- Zero every step's hits and repetitions.
local function f_clearSteps(lesson)
	for _, s in ipairs(lesson.steps) do
		f_clearStepHits(s)
		s.repsdone = 0
	end
	dojo.data.performed = true
end

-- Restart lesson index from step one; failed counts toward hintafter and demoafter (not in a demo).
-- keepSteps: only the current step's attempt is lost, not passed steps or repetitions.
function dojo.f_restartAttempt(index, failed, keepSteps)
	local d = dojo.data
	local lesson = d.lessons[index]
	if failed and dojo.demo == nil and not dojo.demoOnly then
		lesson.fails = (lesson.fails or 0) + 1
	end
	d.nohitinstance = d.stateinstance
	if keepSteps then
		f_clearStepHits(lesson.steps[d.currentlessonstep])
	else
		d.currentlessonstep = 1
		f_clearSteps(lesson)
	end
	d.currentlessonmicrostep = 1
	d.comboCounter = 0
	d.validfortickcount, d.windowExpired = 0, false
	d.stringUnit = nil
end

-- Lesson ct passed: count the rep, then record the clear, start the banner and advance if set.
local function f_passLesson(ct)
	local d = dojo.data
	local lesson = d.lessons[ct]
	-- Demonstrations-only records its own clears (f_demoTick).
	local watching = dojo.demo ~= nil or dojo.demoOnly
	if not watching then
		lesson.repsdone = (lesson.repsdone or 0) + 1
	end
	if watching or lesson.repsdone < (lesson.reps or 1) then
		dojo.f_restartAttempt(ct)
		-- Keep the finishing combo's count so its next frame isn't a fresh hit.
		d.comboCounter = comboCount()
		return
	end
	lesson.repsdone = 0
	dojo.f_stopScript(2)
	-- A take that clears the lesson ends here; one not yet recording holds nothing.
	if dojo.rec ~= nil and dojo.rec.phase == 'recording' then
		dojo.f_finishRecording(false)
	end
	dojo.f_markCleared(lesson, roundTime() - lesson.starttick)
	dojo.selectDirty = true
	-- The banner is for this lesson, though ct moves on next frame.
	d.successlesson = ct
	if d.autoadvance then
		d.currentlesson = ct + 1
		-- Advancing is entering the next lesson, as f_gotoLesson does: reps start over, pages and demo show again.
		local nextLesson = d.lessons[ct + 1]
		if nextLesson ~= nil then
			nextLesson.repsdone = 0
			f_clearSteps(nextLesson)
			nextLesson.pagesSeen = false
			nextLesson.demoSeen = false
		end
	end
	-- Spend the state in force, so a no-hit first step needs a new entry.
	d.nohitinstance = d.stateinstance
	d.currentlessonstep = 1
	d.comboCounter = 0
	if ct < #d.lessons or (not d.autoadvance and ct == #d.lessons) then
		local s = dojo.ui.success
		if s.front.displaytime == -1 and s.bg.displaytime == -1 then
			dojo.draw.success = math.max(animGetLength(f_anim(s.front)), animGetLength(f_anim(s.bg)), s.text.displaytime)
		else
			dojo.draw.success = math.max(s.front.displaytime, s.bg.displaytime, s.text.displaytime)
		end
		if dojo.ui.resetonsuccess == true then
			dojo.f_startFade()
		end
	end
	-- No banner: release the lesson start here (the last lesson's is All Clear's).
	if dojo.draw.success == 0 and d.currentlesson <= #d.lessons then
		lesson.active = false
		d.active = false
	end
end

-- Step cts's last microstep (ctms) was met: count the repetition, or move past the step, and past the
-- lesson when it was the last.
local function f_passStep(ct, cts, ctms)
	local d = dojo.data
	local lesson = d.lessons[ct]
	local step = lesson.steps[cts]
	d.currentlessonmicrostep = 1
	d.validfortickcount = step.validfortickcount[ctms] or 0
	d.windowExpired = false
	if lesson.stickysteps then
		-- No link to the next step, so no window; and the helper passes don't judge this frame again.
		d.validfortickcount = 0
		d.passframe = d.frame
		f_clearStepHits(step)
		step.repsdone = step.repsdone + 1
		-- The next repetition needs the move done again. A demo passes the step on one.
		d.performed = step.repsdone >= step.reps or dojo.demo ~= nil or dojo.demoOnly == true
		if not d.performed then
			return
		end
		step.repsdone = 0
	end
	d.currentlessonstep = cts + 1
	if d.currentlessonstep > #lesson.steps then
		f_passLesson(ct)
	end
end

-- Mark the step's move as done again when P1, or the helper in force, newly enters one of its states.
local function f_trackPerformed(helper, step)
	local d = dojo.data
	local sn, fresh = stateNo(), false
	if helper == nil then
		fresh = d.stateinstance ~= d.performedinstance
		d.performedinstance = d.stateinstance
	else
		d.helperstates = d.helperstates or {}
		local hid, st = id(), time()
		local last = d.helperstates[hid]
		fresh = last == nil or last.sn ~= sn or st < last.st
		d.helperstates[hid] = {sn = sn, st = st}
	end
	if not fresh then
		return
	end
	local want = step.stateno[1]
	if want == nil or #want == 0 then
		d.performed = true
		return
	end
	for _, s in ipairs(want) do
		if s == sn then
			d.performed = true
			return
		end
	end
end

-- Whether the dummy's state is in the microstep's p2stateno (any when none listed).
local function f_p2StateOk(step, mi)
	local want = step.p2stateno[mi]
	if want == nil or #want == 0 then
		return true
	end
	local p2 = dojo.data.ev ~= nil and dojo.data.ev.p2State or nil
	for _, s in ipairs(want) do
		if s == p2 then
			return true
		end
	end
	return false
end

-- Per-frame bookkeeping with P1 in force: count state entries and stamp this frame's events.
local function f_trackEvents()
	local d = dojo.data
	local sn, st = stateNo(), time()
	local newinstance = sn ~= d.laststateno or (d.laststatetime ~= nil and st < d.laststatetime)
	if newinstance then
		d.stateinstance = d.stateinstance + 1
	end
	d.laststateno, d.laststatetime = sn, st
	d.frame = (d.frame or 0) + 1
	local ev = d.ev
	if ev == nil then
		ev = {}
		d.ev = ev
	end
	local kind = dojo.t_guardStates[sn]
	if kind ~= nil and newinstance and (sn == 150 or sn == 152 or sn == 154) then
		ev.guardFrame, ev.guardKind = d.frame, kind
	end
	local mt = moveType()
	if mt == 'H' and ev.lastMoveType ~= 'H' then
		ev.hitFrame = d.frame
	end
	ev.lastMoveType = mt
	local mg = moveGuarded()
	if mg > 0 and ((ev.lastGuarded or 0) == 0 or mg < ev.lastGuarded) then
		ev.guardedFrame = d.frame
	end
	ev.lastGuarded = mg
	-- Ticks since P1's projectile was last blocked; -1 when the last contact wasn't a block.
	local okp, pg = pcall(projGuardedTime, 0)
	pg = okp and tonumber(pg) or -1
	if pg >= 0 and ((ev.lastProjGuarded or -1) < 0 or pg < ev.lastProjGuarded) then
		ev.projGuardedFrame = d.frame
	end
	ev.lastProjGuarded = pg
	player(2)
	local p2 = stateNo()
	local p2t = time()
	if p2 ~= ev.p2State or (ev.p2Time ~= nil and p2t < ev.p2Time) then
		ev.p2Frame = d.frame
	end
	ev.p2State, ev.p2Time = p2, p2t
	player(1)
end

-- Judge an event step (guard, isguarded, dummy state) on this frame's events; P1's pass only.
local function f_judgeEventStep(ct, cts, ctms, statecheck, animcheck)
	local d, ev = dojo.data, dojo.data.ev or {}
	local step = d.lessons[ct].steps[cts]
	local sticky = d.lessons[ct].stickysteps
	local happened, failed = false, false
	if step.guard[ctms] ~= nil then
		local want = step.guard[ctms]
		happened = ev.guardFrame == d.frame and (want == 'any' or want == ev.guardKind)
		failed = not happened and ev.hitFrame == d.frame
	elseif step.isguarded[ctms] then
		if step.projid[ctms] ~= nil and #step.projid[ctms] > 0 then
			-- A projectile block counts on one of the step's projids, fired from its states if it lists any.
			if ev.projGuardedFrame == d.frame then
				local want = step.stateno[ctms]
				for _, id in ipairs(step.projid[ctms]) do
					local ok, t = pcall(projGuardedTime, id)
					if ok and tonumber(t) ~= nil and tonumber(t) >= 0 then
						if want == nil or #want == 0 or statecheck then
							happened = true
						else
							for _, s in ipairs(want) do
								if d.projsource[id] == s then
									happened = true
									break
								end
							end
						end
						if happened then
							break
						end
					end
				end
			end
		else
			happened = ev.guardedFrame == d.frame and statecheck and animcheck
		end
		-- A repetition needs the move done again, not another hit of the same one.
		if sticky and ctms == 1 and (step.stephitscount[1] or 0) == 0 and d.performed == false then
			happened = false
		end
		-- Blockstring: each isguarded unit must land before the dummy leaves blockstun (with stickysteps,
		-- only within one step).
		local ps, pm = nil, nil
		if ctms > 1 then
			ps, pm = step, ctms - 1
		elseif cts > 1 and not sticky then
			ps = d.lessons[ct].steps[cts - 1]
			pm = ps.numofmicrosteps
		end
		if not happened and ps ~= nil and ps.isguarded[pm] then
			local unit = cts .. ':' .. ctms
			if d.stringUnit ~= unit then
				d.stringUnit, d.stringSeen = unit, false
			end
			if dojo.t_guardStates[ev.p2State] ~= nil then
				d.stringSeen = true
			else
				failed = d.stringSeen
			end
		end
	else
		happened = ev.p2Frame == d.frame
	end
	if failed or (not happened and d.windowExpired) then
		dojo.f_restartAttempt(ct, true, sticky)
		return
	end
	if happened and f_p2StateOk(step, ctms) then
		step.stephitscount[ctms] = (step.stephitscount[ctms] or 0) + 1
		if step.stephitscount[ctms] >= math.max(step.hitcount[ctms] or 1, 1) then
			-- Past the microstep, and past the step, and the lesson, when it was the last.
			step.stephitscount[ctms] = 0
			d.stringUnit = nil
			d.currentlessonmicrostep = ctms + 1
			d.validfortickcount = step.validfortickcount[ctms] or 0
			d.windowExpired = false
			d.comboCounter = comboCount()
			if d.currentlessonmicrostep > step.numofmicrosteps then
				f_passStep(ct, cts, ctms)
			end
		end
	end
end

-- One judging pass over the current microstep for P1 (helper nil) or a helper: advance or lose.
local function f_judge(helper, ct, cts, ctms)
	local d = dojo.data
	if ct > #d.lessons or dojo.draw.success ~= 0 or dojo.draw.fade ~= 0 or not d.active then
		return
	end
	local step = d.lessons[ct].steps[cts]
	local sticky = d.lessons[ct].stickysteps
	if sticky and (d.passframe == d.frame or cts ~= d.currentlessonstep or ctms ~= d.currentlessonmicrostep) then
		-- An earlier pass this frame already moved on.
		return
	end
	-- Whether an attempt is under way before this microstep's own hits.
	local begun = ctms > 1 or (cts > 1 and not sticky)
	if step.hitcount[ctms] == nil then
		step.hitcount[ctms] = -1
	end
	-- What hit the dummy: a projectile (projid, anim) or a character (state, anim).
	local projid, attackerstate, attackeranim = -1, nil, nil
	player(2)
	if getHitVar('frame') then
		local attackerid = getHitVar('playerId')
		projid = getHitVar('projid')
		player(1)
		if projid >= 0 then
			-- Redirect to the owner first so numProjId asks the right character.
			if playerId(attackerid) and numProjId(projid) > 0 then
				attackeranim = projVar(projid, 0, 'anim')
			end
		elseif playerId(attackerid) then
			attackerstate = stateNo()
			attackeranim = anim()
		end
	end
	player(1)
	if sticky and ctms == 1 and comboCount() < d.comboCounter then
		-- The combo that passed the last step ended: the next one counts from its first hit.
		d.comboCounter = comboCount()
	end
	local newhit = comboCount() > d.comboCounter
	-- One state entry satisfies one no-hit step, not one per frame.
	local newstate = d.stateinstance ~= d.nohitinstance
	local nohitok = step.hitcount[ctms] == 0 and newstate
	local isprojstep = step.isproj[ctms] or step.projid[ctms] ~= nil
	if helper ~= nil then
		helperIndex(helper)
	end
	-- A repetition needs the move done again, not another hit of the same one.
	local performed = true
	if sticky then
		f_trackPerformed(helper, step)
		performed = d.performed ~= false or ctms > 1 or (step.stephitscount[1] or 0) > 0
	end
	-- A projectile remembers the state it was fired from.
	for i = 0, numProj() - 1 do
		local ptime, pid = projVar(-1, i, 'time'), projVar(-1, i, 'projid')
		if ptime ~= nil and pid ~= nil and ptime <= 1 then
			d.projsource[pid] = stateNo()
		end
	end
	-- stateno and animno: one of those listed, or any when none are.
	local launchstate = projid >= 0 and d.projsource[projid] or nil
	local want = step.stateno[ctms]
	local statecheck = want == nil or #want == 0
	for k = 1, want ~= nil and #want or 0 do
		if stateNo() == want[k] or attackerstate == want[k] or launchstate == want[k] then
			statecheck = true
			break
		end
	end
	local animcheck = true
	if step.animno[ctms] ~= nil then
		animcheck = false
		local anims = step.animno[ctms]
		for k = 1, #anims do
			if anim() == anims[k] or attackeranim == anims[k] then
				animcheck = true
				break
			end
		end
	end
	-- The validfortickcount window counts down in P1's pass, not during (super)pauses.
	if helper == nil and d.validfortickcount > 0 and not paused() and pauseTime() == 0 then
		d.validfortickcount = d.validfortickcount - 1
		if d.validfortickcount == 0 then
			d.windowExpired = true
		end
	end
	-- Event steps are judged on events, so combo-drop resets don't apply.
	if step.guard[ctms] ~= nil or step.isguarded[ctms] or (step.p2stateno[ctms] ~= nil and #step.p2stateno[ctms] > 0
		and #step.stateno == 0 and #step.animno == 0 and #step.projid == 0) then
		if helper == nil then
			f_judgeEventStep(ct, cts, ctms, statecheck, animcheck)
		end
		player(1)
		return
	end
	local helpercheck, projcheck = false, false
	if step.ishelper[ctms] and statecheck and animcheck then
		-- Helper projectiles score on the root, so match them by projid.
		helpercheck = ((moveHit() > 0 or projid >= 0) and newhit) or step.isthrow[ctms] or nohitok
	end
	if isprojstep then
		local wantids = step.projid[ctms]
		if step.hitcount[ctms] == 0 then
			-- No-hit steps match on state alone; projid doesn't apply.
			projcheck = statecheck and animcheck and newstate
		elseif wantids == nil then
			-- Legacy step with no projid: match stateno as before, but require a real hit.
			projcheck = statecheck and animcheck and projid >= 0 and newhit
		elseif helper == nil and projid >= 0 and newhit then
			-- Match ProjIDs once per frame, in P1's pass, or a step advances twice.
			for k = 1, #wantids do
				if projid == wantids[k] then
					-- statecheck separates moves sharing a ProjID; free when no stateno is set.
					projcheck = statecheck and animcheck
					break
				end
			end
		end
	end
	local maincharcheck = statecheck and not isprojstep and not step.ishelper[ctms] and animcheck
		and ((moveHit() > 0 and newhit) or step.isthrow[ctms] or nohitok)
	-- validforvarvalpairs: each var, read through this pass, must hold its value.
	local varsok = true
	for i = 1, step.validforvar ~= nil and #step.validforvar or 0 do
		varsok = varsok and var(step.validforvar[i]) == step.validforval[i]
	end
	if (maincharcheck or projcheck or helpercheck) and performed and varsok and f_p2StateOk(step, ctms) then
		if step.hitcount[ctms] >= 1 then
			if step.stephitscount[ctms] == 0 then
				step.comboCountonstep[ctms] = comboCount()
			end
			if comboCount() - step.stephitscount[ctms] == step.comboCountonstep[ctms] then
				step.stephitscount[ctms] = step.stephitscount[ctms] + 1
			end
		elseif step.hitcount[ctms] == 0 then
			step.stephitscount[ctms] = 0
			-- Spend the entry that satisfied this no-hit step.
			d.nohitinstance = d.stateinstance
		end
		if step.hitcount[ctms] == step.stephitscount[ctms] then
			-- Passed when counterhit (if asked) landed and a multi-hit combo is exactly its hits long.
			if (comboCount() > 0 and (step.iscounterhit[ctms] and moveCountered() > 0) or not step.iscounterhit[ctms]) or step.hitcount[ctms] == 0 then
				if (step.hitcount[ctms] > 1 and comboCount() == step.stephitscount[ctms] + step.comboCountonstep[ctms] - 1) or step.hitcount[ctms] == 1 or step.hitcount[ctms] == 0 then
					d.currentlessonmicrostep = ctms + 1
					d.validfortickcount = step.validfortickcount[ctms] or 0
					d.windowExpired = false
					d.comboCounter = comboCount()
				elseif ((comboCount() == 0 and step.hitcount[ctms] ~= 0) and d.validfortickcount == 0) or (d.validfortickcount > 0 and comboCount() > d.comboCounter) then
					dojo.f_restartAttempt(ct, (begun and d.comboCounter > 0) or step.stephitscount[ctms] > 0, sticky)
				end
			end
			-- Past the last microstep: next step; past the last step: lesson passed.
			if d.currentlessonmicrostep > step.numofmicrosteps then
				if step.hitcount[ctms] ~= 0 and comboCount() == 0 and comboCount() == d.comboCounter then
					d.comboCounter = d.comboCounter + 1
				else
					d.comboCounter = comboCount()
				end
				f_passStep(ct, cts, ctms)
			end
		end
	elseif ((comboCount() == 0 and step.hitcount[ctms] ~= 0) and d.validfortickcount == 0) or (d.validfortickcount > 0 and comboCount() > d.comboCounter)
		or (d.windowExpired and d.validfortickcount == 0 and comboCount() == 0) then
		-- Combo dropped, overran or window expired: progress made, or an expired window, loses the attempt.
		local underway = (begun and d.comboCounter > 0) or (step.stephitscount[ctms] or 0) > 0
		if d.windowExpired and not underway then
			dojo.f_restartAttempt(ct, true, sticky)
		elseif (cts == 1 and ctms == 1) or d.validfortickcount > 0 or underway then
			dojo.f_restartAttempt(ct, underway, sticky)
		else
			-- Hit step after non-hit steps: no combo to lose, so wait for the hit.
			d.comboCounter = 0
		end
	end
	player(1)
end

-- Start a fresh run from the first lesson with the total timer armed.
function dojo.f_startSpeedrun()
	if dojo.data == nil or #dojo.data.lessons == 0 then
		return
	end
	dojo.f_gotoLesson(1, true, true)
	dojo.data.runValid = true
end

-- Every frame of a Dojo match (hooked on each enabled profile's game mode).
function dojo.f_matchLoop()
	-- Lay the canvas out for the current aspect; no-op once settled.
	dojo.f_syncAspect()
	dojo.f_listClosedCheck()
	-- Drop the shield once no demo or take's countdown runs and the press is released. Demonstrations-only
	-- keeps it all match, the pages and list reading P1 through the watcher; with no watcher they need P1 back.
	if dojo.shield ~= nil then
		if paused() then
			dojo.shield.released = false
		end
		if dojo.demo == nil and (dojo.rec == nil or dojo.rec.lead == 0) and not dojo.f_shieldHeld()
			and (not dojo.demoOnly or (dojo.shield.watcher == nil and (dojo.pages ~= nil or (dojo.select ~= nil and dojo.select.open)))) then
			dojo.f_shieldOff()
		end
	end

	if roundStart() then
		dojo.f_cancelRecording()
		dojo.f_endDemo(false)
		dojo.f_stopScript(1)
		dojo.f_stopScript(2)
		dojo.data = nil
		-- Empty the lesson list back to the items and loop the section declared.
		local p = dojo.profile
		if p.listNode ~= nil and p.listTail ~= nil then
			p.listNode.items = p.listTail
			p.listNode.item = 1
			p.listNode.cursorPosY = 1
			p.listNode.moveTxt = 0
			p.listNode.loop = p.listLoop
		end
		if p.rootNode ~= nil and p.rootItems ~= nil then
			p.rootNode.items = p.rootItems
			p.rootNode.item = 1
			p.rootNode.cursorPosY = 1
			p.rootNode.moveTxt = 0
		end
		dojo.select = nil
		dojo.pages = nil
		dojo.selectDirty = false
		dojo.p1selref = nil
		dojo.p2selref = nil
		-- The textbox portrait is P1's or P2's; the next round may have someone else.
		dojo.ui.textbox.portrait.AnimData = nil
		dojo.ui.textbox.typing = nil
		lessonsExist = dojo.f_lessonsFor(start.f_getCharData(start.p[1].t_selected[1].ref), true)
		-- Demonstrations-only: shield P1 from the first frame. Characters that buffer commands
		-- (sf3_ken) act on presses made while they had no control as soon as it comes back.
		if dojo.demoOnly and lessonsExist then
			dojo.f_shieldOn()
		end
	end
	if dojo.p1selref == nil and start.p[1].t_selected[1].ref ~= nil then
		dojo.p1selref = start.p[1].t_selected[1].ref
	end
	local p2sel = start.p[2].t_selected[1]
	if dojo.p2selref == nil and p2sel ~= nil and p2sel.ref ~= nil then
		dojo.p2selref = p2sel.ref
	end
	if roundState() ~= 2 then
		return
	end

	if not lessonsExist then
		-- No lessons for this character: an idle dummy, both at full life.
		player(2)
		setAILevel(0)
		mapSet('_iksys_dojoSetLife', lifeMax())
		player(1)
		mapSet('_iksys_dojoDummyControl', 0)
		mapSet('_iksys_dojoSetLife', lifeMax())
		f_drawText(dojo.ui.counter, f_node(dojo.ui.counter, 'nodata').text)
		return
	end

	local d = dojo.data
	if d == nil then
		-- First fight frame: build the match, restore the pre-fight pick, start a speedrun or open the list.
		dojo.f_buildMatch()
		dojo.f_resetPauseMenu()
		d = dojo.data
		-- The pick is found by name, since f_buildMatch may have dropped lessons.
		local pickLost = false
		if dojo.pendingLesson ~= nil then
			pickLost = true
			for i, l in ipairs(d.lessons) do
				if l.name == dojo.pendingLesson then
					d.currentlesson = i
					pickLost = false
					break
				end
			end
			dojo.pendingLesson = nil
		end
		-- Arm both clocks before anything reads them.
		dojo.f_armTimers(d.currentlesson, true)
		-- Speedrun or list off goes straight in; otherwise ask, unless asked pre-fight.
		local mode = dojo.ui.listdisplay
		if dojo.f_speedrunEnabled() then
			dojo.f_startSpeedrun()
		elseif dojo.track == 'game' then
			if pickLost then
				dojo.f_openSelect()
			end
		elseif mode == 'start' or (mode == 'select' and (d.varGated or pickLost)) then
			dojo.f_openSelect()
		end
		return
	end

	-- The select view, then the pages, own the frame while open.
	if dojo.select ~= nil and dojo.select.open then
		if not paused() then
			dojo.f_selectLoop(dojo.select, true)
		end
		return
	end
	if dojo.pages ~= nil then
		if not paused() then
			dojo.f_pagesLoop()
		end
		return
	end
	-- Game Tutorial: a lesson needing another P1, dummy or stage ends the match for a relaunch.
	if dojo.track == 'game' then
		local l = d.lessons[d.currentlesson]
		if dojo.relaunchLesson == nil and not paused() and dojo.draw.success == 0 and l ~= nil then
			local p1, p2, stage = dojo.f_gameCast(l)
			if p1 ~= dojo.gameP1 or p2 ~= dojo.gameP2 or stage ~= dojo.gameStage then
				dojo.relaunchLesson = l.name
				-- Demonstrations-only keeps P1 shielded while the match winds down, as f_gotoLesson does.
				dojo.f_endDemo(false, dojo.demoOnly)
				dojo.f_stopScript(1)
				dojo.f_stopScript(2)
				endMatch()
				start.characterchange = true
			end
		end
		if dojo.relaunchLesson ~= nil then
			return
		end
	end
	if dojo.demo ~= nil and not paused() then
		dojo.f_demoTick()
	end
	-- Start the lesson once no fade runs; pages it opens own the frame.
	if not d.active and dojo.draw.fade == 0 and f_beginLesson() then
		return
	end
	d.wasPaused = paused()

	-- The lesson, step and microstep this frame draws and judges.
	local ct, cts, ctms = d.currentlesson, d.currentlessonstep, d.currentlessonmicrostep
	-- A take's countdown shows the lesson it is about to record.
	local counting = dojo.rec ~= nil and dojo.rec.left > 0 and dojo.draw.fade == 0
	if (d.active or counting) and ct <= #d.lessons and dojo.draw.success == 0 then
		f_drawHUD(ct)
		f_drawSteps(ct, cts)
	elseif d.active and ct > #d.lessons then
		-- All clear: record the speedrun once, run the banner and show the stopped clocks.
		if not d.allclear and dojo.f_speedrunEnabled() and d.runValid then
			dojo.f_markCleared(nil, roundTime() - d.starttick)
			d.runValid = false
		end
		if dojo.draw.allclear ~= 0 then
			f_drawSuccess('allclear', ct - 1)
		end
		d.allclear = true
		dojo.draw.success = 0
		f_drawText(dojo.ui.counter, dojo.ui.counter.allclear.text)
		if d.displaytimers.totaltimer then
			f_drawText(dojo.ui.totaltimer, (dojo.ui.totaltimer.text:gsub('%%s', f_clock(d.elapsedtime))))
		end
		if d.displaytimers.lessontimer then
			f_drawText(dojo.ui.currenttimer, (dojo.ui.currenttimer.text:gsub('%%s', f_clock(d.lessons[ct - 1].elapsedtime))))
		end
	end
	-- A lesson up without pages or demo starts its demo: demonstrations-only every time, demonstrations
	-- first once per entry (not in a speedrun), the player getting the lesson when it ends or is skipped.
	local l = d.lessons[ct]
	if dojo.demo == nil and dojo.pages == nil and d.active and dojo.draw.success == 0 and dojo.draw.fade == 0
		and l ~= nil and l.demoscript ~= '' then
		if dojo.demoOnly then
			dojo.f_startDemo(ct, not d.demoOnlyPlayed)
		elseif l.demofirst and not l.demoSeen and not dojo.f_speedrunEnabled() then
			-- In place once a fade has put the pair where this lesson starts them; at match start, or
			-- after an auto-advance with no ResetOnSuccess, it fades them into place first.
			dojo.f_startDemo(ct, dojo.draw.placed == ct)
		end
	end

	-- Judge P1's pass, then banner/fade/reset, then each helper's pass unless P1's cleared the lesson.
	player(1)
	f_trackEvents()
	f_judge(nil, ct, cts, ctms)
	-- reset.buttonpress: keys joined by &, every one held.
	local resetHeld = false
	local combo = dojo.ui.reset.buttonpress
	if combo and combo ~= '' then
		for key in string.gmatch(combo, '[^&]+') do
			resetHeld = inputTime(key) > 0
			if not resetHeld then
				break
			end
		end
	end
	if dojo.draw.success > 0 then
		-- The banner is for the lesson that earned it, not whichever one ct has moved on to.
		f_drawSuccess('success', d.successlesson or ct)
	elseif d.wasPaused then
		-- Hold the fade and reposition where they are while the pause menu is open.
	elseif dojo.draw.fade > 0 and (dojo.ui.resetonsuccess == true or dojo.draw.fadetriggered) then
		if dojo.draw.fade < dojo.draw.fadein + dojo.draw.fadeout then
			f_fade()
		else
			-- A success fade starts once the dummy stands; its button jam waits out the fade.
			player(2)
			if stateNo() == 0 or dojo.draw.fadetriggered then
				mapSet('_iksys_dojoButtonJamDelay', dojo.draw.fade)
				f_fade()
			end
			player(1)
		end
	elseif resetHeld and dojo.draw.fade == 0 and dojo.ui.reset.enabled and d.currentlesson <= #d.lessons then
		-- A reset restarts the attempt clock but not the run timer.
		dojo.f_armTimers(d.currentlesson)
		dojo.f_startFade()
		dojo.draw.fadetriggered = true
	elseif dojo.draw.fade == 0 then
		dojo.draw.fadetriggered = false
	end
	if dojo.draw.success == 0 then
		player(1)
		for i = 1, numHelper() do
			f_judge(i, ct, cts, ctms)
		end
	end
	player(1)
	if not paused() then
		dojo.f_scriptTick()
	end
	dojo.f_recordTick()
end

--;========== Lesson select view ==========
-- Two views of one list: the match-load list (dojo.select) and the pause Lesson List (listNode).

-- Pause section for keys, sounds and value names: the profile's own, else (unless own) [Pause Menu].
function dojo.f_pauseSec(own)
	if motif.pause_menu == nil then
		return nil
	end
	local sec = motif.pause_menu[dojo.profile.pauseSection]
	if sec == nil and not own then
		sec = motif.pause_menu.pause_menu
	end
	return sec
end

function dojo.f_speedrunEnabled()
	return menu.tutorialspeedrun == 1 and not dojo.demoOnly
end

-- A list's filters: All, each chapter in first-seen order, then Other; no chapters means All only.
local function f_filterOrder(arr)
	local t, seen, other = {'all'}, {}, false
	for _, l in ipairs(arr) do
		if l.chapter == '' then
			other = true
		elseif not seen[l.chapter] then
			seen[l.chapter] = true
			t[#t + 1] = l.chapter
		end
	end
	if other and #t > 1 then
		t[#t + 1] = 'other'
	end
	return t
end

-- Gated file: locked until the file's previous lesson is cleared.
function dojo.f_isLocked(index, arr, ref)
	arr = arr or (dojo.data ~= nil and dojo.data.lessons or nil)
	-- Demonstrations-only never locks: every lesson is open to be watched in any order.
	if arr == nil or arr[index] == nil or not arr[index].gated or dojo.demoOnly then
		return false
	end
	for i = index - 1, 1, -1 do
		if arr[i].file == arr[index].file then
			local rec = dojo.f_record(arr[i], false, ref)
			return rec == nil or not rec.cleared
		end
	end
	return false
end

local t_catDefault = {all = 'All', other = 'Other'}

-- A list's rows (active filter's lessons, then the section tail unless withTail is false) and header.
function dojo.f_buildSelectItems(arr, ref, withTail)
	arr = arr or (dojo.data ~= nil and dojo.data.lessons or nil)
	if arr == nil then
		return {}
	end
	local order = f_filterOrder(arr)
	-- A filter this list doesn't offer (another character's chapter) falls back to All.
	local filter = 'all'
	for _, f in ipairs(order) do
		if f == dojo.selectFilter then
			filter = f
		end
	end
	dojo.selectFilter = filter
	local sec = dojo.f_pauseSec(true)
	local names = sec ~= nil and type(sec.menu) == 'table' and sec.menu.valuename or {}
	local header = {cat = filter, entries = {}}
	local items = {}
	for _, f in ipairs(order) do
		local n, done = 0, 0
		for i, l in ipairs(arr) do
			if f == 'all' or f == (l.chapter ~= '' and l.chapter or 'other') then
				n = n + 1
				local rec = dojo.f_record(l, false, ref)
				if rec ~= nil and rec.cleared then
					done = done + 1
				end
				if f == filter then
					items[#items + 1] = {itemname = 'tutorialentry', paramname = 'tutorialentry', displayname = l.name,
						selected = dojo.data ~= nil and i == dojo.data.currentlesson, lesson = i,
						locked = dojo.f_isLocked(i, arr, ref)}
				end
			end
		end
		-- Filter name: menu.valuename.tutorialchapter_<id>, else All / Other / the chapter's name.
		local label = names['tutorialchapter_' .. f] or t_catDefault[f] or dojo.chapterNames[f] or f
		header.entries[#header.entries + 1] = {cat = f, label = label, value = done .. '/' .. n,
			percent = n > 0 and math.floor(done * 100 / n) or 0}
		if f == filter then
			-- Laid out side by side the other filters are visible, so the arrows earn nothing.
			if #order > 1 and dojo.ui.menu.headerdisplay ~= 'sidebyside' then
				label = '< ' .. label .. ' >'
			end
			header.label = label
		end
	end
	dojo.selectHeader = header
	if withTail ~= false and dojo.profile.listTail ~= nil then
		for _, item in ipairs(dojo.profile.listTail) do
			items[#items + 1] = item
		end
	end
	if #items == 0 then
		items[1] = {itemname = 'back', paramname = 'back', displayname = 'Back', vardisplay = '', selected = false}
	end
	return items
end

-- Cursor starts on the first uncleared lesson.
function dojo.f_firstUncleared(items, arr, ref)
	arr = arr or (dojo.data ~= nil and dojo.data.lessons or {})
	local first = nil
	for i, v in ipairs(items) do
		if v.lesson ~= nil then
			if first == nil then
				first = i
			end
			local rec = arr[v.lesson] ~= nil and dojo.f_record(arr[v.lesson], false, ref) or nil
			if (rec == nil or not rec.cleared) and not v.locked then
				return i
			end
		end
	end
	return first or 1
end

-- Rebuild both views' rows after progress changes; resetCursors moves both to the first uncleared.
function dojo.f_refreshSelect(resetCursors)
	if dojo.data == nil then
		return
	end
	local items = dojo.f_buildSelectItems()
	local views = {}
	if dojo.profile.listNode ~= nil then views[#views + 1] = dojo.profile.listNode end
	if dojo.select ~= nil then views[#views + 1] = dojo.select end
	for _, node in ipairs(views) do
		node.items = items
		if resetCursors then
			node.item = dojo.f_firstUncleared(items)
			node.first = 1
		elseif node.item > #items then
			node.item = #items
		end
	end
	dojo.selectDirty = false
end

-- Step through the filters; true if moved. In a match both views follow; node.list lists stand alone.
local function f_cycleFilter(node, dir)
	local order = f_filterOrder(node.list or dojo.data.lessons)
	if #order < 2 then
		return false
	end
	local idx = 1
	for i, f in ipairs(order) do
		if f == dojo.selectFilter then
			idx = i
		end
	end
	dojo.selectFilter = order[(idx - 1 + dir) % #order + 1]
	if node.list == nil then
		dojo.f_refreshSelect(true)
	else
		node.items = dojo.f_buildSelectItems(node.list, node.ref, false)
		node.item = dojo.f_firstUncleared(node.items, node.list, node.ref)
		node.first = 1
	end
	return true
end

-- Mark the Lesson List closed whenever it isn't the pause page on show, so it refocuses on reopen.
function dojo.f_listClosedCheck()
	local node = dojo.profile.listNode
	if node ~= nil and (type(menu) ~= 'table' or menu.currentMenu == nil or menu.currentMenu[1] ~= node.loop) then
		node.shown = false
	end
end

-- Freeze both players while the view is up; dojo.zss releases it if not refreshed.
function dojo.f_menuHold(on)
	local v = 0
	if on then
		v = 10
	end
	player(2)
	mapSet('_iksys_dojoMenuOpen', v)
	player(1)
	mapSet('_iksys_dojoMenuOpen', v)
end

-- Open the match-load list on the first uncleared lesson, players held.
function dojo.f_openSelect()
	if dojo.select == nil or dojo.data == nil or #dojo.data.lessons == 0 then
		return
	end
	dojo.f_refreshSelect()
	dojo.select.item = dojo.f_firstUncleared(dojo.select.items)
	dojo.select.first = 1
	dojo.select.openDelay = 10
	local it = dojo.select.items[dojo.select.item]
	if it ~= nil and it.lesson ~= nil then
		dojo.data.currentlesson = it.lesson
	end
	dojo.select.open = true
	dojo.f_menuHold(true)
	local sec = dojo.f_pauseSec()
	if sec ~= nil then
		sndPlay(motif.Snd, sec.enter.snd[1], sec.enter.snd[2])
	end
end

function dojo.f_armTimers(index, wholeRun)
	if dojo.data == nil then
		return
	end
	local now = roundTime()
	if wholeRun then
		dojo.data.starttick = now
		dojo.data.elapsedtime = 0
	end
	if dojo.data.lessons[index] ~= nil then
		dojo.data.lessons[index].starttick = now
	end
end

--;---------- Drawing the list ----------
-- A row or header's node: category state.key, generic state.key, category key, then generic key.
local function f_style(base, cat, state, key)
	local c = type(base[cat]) == 'table' and base[cat] or nil
	if state ~= nil then
		if c ~= nil and type(c[state]) == 'table' and type(c[state][key]) == 'table' then
			return c[state][key]
		end
		if type(base[state]) == 'table' and type(base[state][key]) == 'table' then
			return base[state][key]
		end
	end
	if c ~= nil and type(c[key]) == 'table' then
		return c[key]
	end
	return f_node(base, key)
end

-- A status mark or scroll arrow: its art if it names any, otherwise its .text.
local function f_drawMark(node, x, y)
	if (type(node.anim) == 'number' and node.anim >= 0) or (type(node.spr) == 'string' and node.spr ~= '')
		or (type(node.spr) == 'table' and #node.spr > 0) then
		f_drawAnim(node, x, y)
	else
		f_drawText(node, node.text, x, y)
	end
end

function dojo.f_selectDraw(node)
	-- Drawn pre-fight on the motif's aspect and in a match on the stage's.
	dojo.f_syncAspect()
	local m = dojo.ui.menu
	local t = node.items
	local visible = math.min(m.visibleitems, #t)
	-- Keep the cursor inside the window, and the window inside the list.
	node.first = node.first or 1
	if node.item < node.first then
		node.first = node.item
	elseif node.item > node.first + visible - 1 then
		node.first = node.item - visible + 1
	end
	node.first = math.max(1, math.min(node.first, #t - visible + 1))
	-- Dim what's behind the menu; its window is in screen space.
	f_drawRect(m.overlay, 0, 0)
	f_drawAnim(m.bg, m.pos[1], m.pos[2])
	f_drawText(m.title, m.title.text, m.pos[1], m.pos[2])
	-- The filter banner stays above the list; side by side shows every filter, else only the active one.
	local h = dojo.selectHeader
	if h ~= nil then
		local side = m.headerdisplay == 'sidebyside'
		for k, e in ipairs(h.entries) do
			if side or e.cat == h.cat then
				local x, y = m.pos[1] + m.header.offset[1], m.pos[2] + m.header.offset[2]
				local state, label = 'active', h.label
				if side then
					x, y = x + m.header.spacing[1] * (k - 1), y + m.header.spacing[2] * (k - 1)
					state, label = e.cat == h.cat and 'active' or nil, e.label
				end
				f_drawAnim(f_style(m.header, e.cat, state, 'bg'), x, y)
				f_drawText(f_style(m.header, e.cat, state, 'text'), label, x, y)
				-- %s is the cleared tally (3/5), %p the percentage cleared.
				local val = f_style(m.header, e.cat, state, 'value')
				if val.text ~= '' then
					f_drawText(val, (val.text:gsub('%%s', e.value):gsub('%%p', tostring(e.percent))), x, y)
				end
			end
		end
	end
	local arr = node.list or (dojo.data ~= nil and dojo.data.lessons or nil)
	for row = 0, visible - 1, 1 do
		local i = node.first + row
		local item = t[i]
		if item == nil then
			break
		end
		local x = m.pos[1] + m.spacing[1] * row
		local y = m.pos[2] + m.spacing[2] * row
		local active = i == node.item
		-- A row wears its lesson's chapter look; the section's own items count as Other.
		local lesson = item.lesson ~= nil and arr ~= nil and arr[item.lesson] or nil
		local cat = lesson ~= nil and lesson.chapter ~= '' and lesson.chapter or 'other'
		if active then
			-- Under the row background, so a screenpack that draws art there still covers it.
			f_drawRect(f_style(m.item, cat, 'active', 'overlay'), x, y)
			f_drawAnim(f_style(m.item, cat, 'active', 'bg'), x, y)
			f_drawAnim(m.cursor, x, y)
		else
			f_drawAnim(f_style(m.item, cat, nil, 'bg'), x, y)
		end
		local state = nil
		if item.locked then
			state = 'locked'
		elseif item.selected then
			state = 'selected'
		elseif active then
			state = 'active'
		end
		f_drawText(f_style(m.item, cat, state, 'text'), item.displayname, x, y)
		if lesson ~= nil then
			local rec = dojo.f_record(lesson, false, node.ref)
			local cleared = rec ~= nil and rec.cleared
			local st = cleared and m.status.cleared or m.status.uncleared
			if item.locked then
				st = m.status.locked
			end
			f_drawMark(st, x + m.status.offset[1], y + m.status.offset[2])
			if cleared and rec.besttime ~= nil then
				f_drawText(m.besttime, (m.besttime.text:gsub('%%s', f_clock(rec.besttime))), x, y)
			end
		end
	end
	if node.first > 1 then
		f_drawMark(m.arrow.up, m.pos[1], m.pos[2])
	end
	if node.first + visible - 1 < #t then
		f_drawMark(m.arrow.down, m.pos[1], m.pos[2])
	end
	f_drawAnim(m.front, m.pos[1], m.pos[2])
end

--;---------- Input ----------
-- A fresh press of keys since name was last asked (autorepeat: every 6 frames after 20).
-- Read from P1's own input, or through the watcher while P1 is shielded.
local function f_pressed(node, name, keys, autorepeat)
	local sh = dojo.shield
	local held = 0
	for _, k in ipairs(type(keys) == 'table' and keys or {keys}) do
		local ok, t
		if sh ~= nil and sh.watcher ~= nil then
			ok, t = pcall(getInputTime, sh.watcher, k)
		else
			ok, t = pcall(inputTime, k)
		end
		if ok and type(t) == 'number' and t > held then
			held = t
		end
	end
	node.inputHeld = node.inputHeld or {}
	local was = node.inputHeld[name] or 0
	node.inputHeld[name] = held
	return (held > 0 and was <= 0) or (autorepeat and held > 20 and (held - 20) % 6 == 0)
end

-- One frame of list input: cursor and filter steps, done, cancel (none standalone, which reads P1).
local function f_listInput(node, sec, standalone)
	local m, k = sec.menu, {}
	if standalone then
		player(1)
	end
	for _, name in ipairs({'next', 'previous', 'add', 'subtract', 'done', 'cancel'}) do
		if not standalone then
			k[name] = getInput(-1, m[name].key)
		elseif name ~= 'cancel' then
			k[name] = f_pressed(node, name, m[name].key, name ~= 'done')
		end
	end
	local dir = k.next and 1 or (k.previous and -1 or 0)
	local filter = k.add and 1 or (k.subtract and -1 or 0)
	return dir, filter, k.done, not standalone and (esc() or k.cancel)
end

-- One frame of a list in a match: standalone is the match-load list, else the pause Lesson List.
function dojo.f_selectLoop(node, standalone)
	local sec = dojo.f_pauseSec()
	if sec == nil or dojo.data == nil or node.items == nil then
		return
	end
	if standalone then
		dojo.f_menuHold(true)
	else
		hook.run("menu.menu.loop")
	end
	if dojo.selectDirty then
		dojo.f_refreshSelect()
	end
	local t = node.items
	if #t == 0 then
		return
	end
	node.item = math.max(1, math.min(node.item, #t))
	-- On opening, the Lesson List centres on the current lesson unless the filter hides it.
	if not standalone and not node.shown then
		node.shown = true
		for i, item in ipairs(t) do
			if item.lesson ~= nil and item.lesson == dojo.data.currentlesson then
				local visible = math.max(1, math.min(dojo.ui.menu.visibleitems or 1, #t))
				node.item = i
				node.first = math.max(1, i - math.floor((visible - 1) / 2))
				break
			end
		end
	end
	for _, item in ipairs(t) do
		if item.lesson ~= nil then
			item.selected = item.lesson == dojo.data.currentlesson
		end
	end
	dojo.f_selectDraw(node)
	local dir, filter, done, cancel = f_listInput(node, sec, standalone)
	-- Draw during fades, but don't act on input until they finish.
	if fadeActive() then
		return
	end
	if not standalone and (not main.pauseMenuActive or menu.pauseExitDelay >= 0) then
		return
	end
	if standalone and node.openDelay ~= nil and node.openDelay > 0 then
		node.openDelay = node.openDelay - 1
		return
	end
	-- Left and right change the chapter filter.
	if filter ~= 0 and f_cycleFilter(node, filter) then
		sndPlay(motif.Snd, sec.cursor.move.snd[1], sec.cursor.move.snd[2])
		return
	end
	-- Up and down move the cursor, wrapping round.
	if dir ~= 0 and #t > 1 then
		node.item = (node.item - 1 + dir) % #t + 1
		sndPlay(motif.Snd, sec.cursor.move.snd[1], sec.cursor.move.snd[2])
	end
	-- Cancel only applies in the pause menu; match-load exits by picking or Back.
	if cancel then
		sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
		menu.currentMenu[1] = menu.currentMenu[2]
		return
	end
	local it = t[node.item]
	if it == nil or not done then
		return
	end
	if it.locked then
		-- Not open yet: the lesson before it in its file has to be cleared first.
		sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
	elseif it.lesson ~= nil then
		sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
		dojo.f_gotoLesson(it.lesson, false, standalone)
	elseif standalone then
		-- Back or another tail item closes the match-load list; both clocks start again.
		sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
		node.open = false
		dojo.f_menuHold(false)
		dojo.f_armTimers(dojo.data.currentlesson, true)
	else
		sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
		menu.currentMenu[1] = menu.currentMenu[2]
	end
end

--;---------- Before the fight ----------
-- Cancelling the pre-fight list steps back to stage select, else P2's pick.
function dojo.f_restoreSelect()
	local snap = dojo.backToSelectSnap
	dojo.backToSelectSnap = nil
	if snap == nil or not dojo.f_inMode() then
		return
	end
	local stageStep = main.stageMenu
	-- Without stage select, back to P2's pick only if P2 was picked, not forced.
	local p2Step = not stageStep and main.selectMenu[2] and main.forceChar[2] == nil and #snap[2].t_selected > 0
	if not stageStep and not p2Step then
		return
	end
	for side = 1, 2 do
		local p, s = start.p[side], snap[side]
		p.numChars = s.numChars
		p.teamEnd = s.teamEnd
		if side == 2 and p2Step then
			p.selEnd = false
			p.t_selected = {}
			p.t_selTemp = {}
			p.t_selCmd = {}
			for _, v in ipairs(s.t_selCmd) do
				table.insert(p.t_selCmd, {cmd = v.cmd, player = v.player, selectState = 0})
			end
		else
			p.selEnd = s.selEnd
			p.t_selected = s.t_selected
			p.t_selTemp = s.t_selTemp
			p.t_selCmd = s.t_selCmd
		end
	end
end

-- Out-of-match lesson list: returns the picked name or nil, and true when empty.
function dojo.f_lessonListLoop(lessons, ref, sec)
	dojo.selectFilter = 'all'
	local node = {list = lessons, ref = ref, item = 1, first = 1}
	node.items = dojo.f_buildSelectItems(node.list, node.ref, false)
	if #node.items == 0 then
		return nil, true
	end
	node.item = dojo.f_firstUncleared(node.items, node.list, node.ref)
	-- Whatever the cursor rests on is the answer; cancel means no answer.
	local picked = node.items[node.item].displayname
	sndPlay(motif.Snd, sec.enter.snd[1], sec.enter.snd[2])
	resetKey()
	esc(false)
	while true do
		local dir, filter, done, cancel = f_listInput(node, sec, false)
		if filter ~= 0 and f_cycleFilter(node, filter) then
			sndPlay(motif.Snd, sec.cursor.move.snd[1], sec.cursor.move.snd[2])
		elseif dir ~= 0 and #node.items > 1 then
			node.item = (node.item - 1 + dir) % #node.items + 1
			sndPlay(motif.Snd, sec.cursor.move.snd[1], sec.cursor.move.snd[2])
		end
		local it = node.items[node.item]
		if cancel then
			esc(false)
			sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
			picked = nil
			break
		elseif done and it ~= nil and it.locked then
			sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
		elseif done then
			sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			if it ~= nil and it.lesson ~= nil then
				picked = it.displayname
			end
			break
		end
		if it ~= nil and it.lesson ~= nil then
			picked = it.displayname
		end
		clearColor(motif.selectbgdef.bgclearcolor[1], motif.selectbgdef.bgclearcolor[2], motif.selectbgdef.bgclearcolor[3])
		bgDraw(motif.selectbgdef.BGDef, 0)
		dojo.f_selectDraw(node)
		bgDraw(motif.selectbgdef.BGDef, 1)
		main.f_preloadTick(2)
		refresh()
	end
	resetKey()
	return picked
end

function dojo.f_preFightMenu()
	-- The Game Tutorial picks its lesson in gametutorial.lua.
	if not dojo.f_inMode() or dojo.track == 'game' or dojo.ui.listdisplay ~= 'select' then
		return
	end
	if type(start.p) ~= 'table' or type(start.p[1]) ~= 'table'
		or type(start.p[1].t_selected) ~= 'table' or start.p[1].t_selected[1] == nil then
		return
	end
	local ref = start.p[1].t_selected[1].ref
	local ok, charData = pcall(start.f_getCharData, ref)
	if not ok or type(charData) ~= 'table' then
		return
	end
	local lessons = dojo.f_lessonsFor(charData)
	if #lessons == 0 then
		return
	end
	-- Var-gated lessons wait for the match-load list.
	for _, l in ipairs(lessons) do
		if l.showforvar[1] ~= nil then
			return
		end
	end
	local sec = dojo.f_pauseSec()
	if sec == nil then
		return
	end
	-- Snapshot the picks so cancelling can step back (f_restoreSelect).
	local snap = {}
	for side = 1, 2 do
		local p = start.p[side]
		snap[side] = {t_selected = p.t_selected, t_selTemp = p.t_selTemp, t_selCmd = p.t_selCmd,
			numChars = p.numChars, teamEnd = p.teamEnd, selEnd = p.selEnd}
	end
	dojo.backToSelect = false
	local picked, empty = dojo.f_lessonListLoop(lessons, ref, sec)
	if empty then
		return
	end
	dojo.pendingLesson = picked
	if picked == nil then
		-- Back one step to the select screen; f_selectVersus calls the fight off.
		dojo.backToSelect = true
		dojo.backToSelectSnap = snap
	end
end

--;========== Instruction pages ==========
local function f_playSnd(snd)
	if type(snd) == 'table' and tonumber(snd[1]) ~= nil and snd[1] >= 0 then
		sndPlay(dojoSnd, snd[1], snd[2] or 0)
	end
end

-- Show a page: build its portrait (system, char or dummy source) and play its sound.
local function f_showPage(p, lesson)
	local pg = lesson.pages[p.page]
	if pg == nil then
		return
	end
	local por = dojo.ui.instructions.portrait
	local pp = type(pg.portrait) == 'table' and pg.portrait or {}
	local spr, anim = por.spr, tonumber(por.anim)
	if pp.spr ~= nil or pp.anim ~= nil then
		spr, anim = pp.spr, pp.anim
	end
	p.portrait = nil
	if spr ~= nil or (anim ~= nil and anim >= 0) then
		local node = {spr = spr, anim = anim, offset = por.offset, scale = por.scale, facing = por.facing,
			layerno = por.layerno, window = por.window}
		if f_portraitAnim(node, pp.source or por.source) then
			p.portrait = node
		end
	end
	f_playSnd(pg.snd or dojo.ui.instructions.page.snd)
end

-- Pages show once per lesson entry and reopen from the pause menu; dojo.pages is set while up.
function dojo.f_openPages(index)
	local lesson = dojo.data ~= nil and dojo.data.lessons[index] or nil
	if lesson == nil or type(lesson.pages) ~= 'table' or #lesson.pages == 0 then
		return false
	end
	lesson.pagesSeen = true
	dojo.pages = {lesson = index, page = 1, ticks = 0}
	dojo.f_menuHold(true)
	f_playSnd(dojo.ui.instructions.snd)
	f_showPage(dojo.pages, lesson)
	return true
end

function dojo.f_closePages()
	dojo.pages = nil
	dojo.f_menuHold(false)
	-- Reading isn't attempt time (a speedrun never opens pages).
	if dojo.data ~= nil then
		dojo.f_armTimers(dojo.data.currentlesson)
	end
end

function dojo.f_pagesLoop()
	local p = dojo.pages
	local lesson = dojo.data.lessons[p.lesson]
	local pg = lesson ~= nil and lesson.pages[p.page] or nil
	if pg == nil then
		dojo.f_closePages()
		return
	end
	dojo.f_syncAspect()
	dojo.f_menuHold(true)
	local ins = dojo.ui.instructions
	local x, y = ins.pos[1], ins.pos[2]
	f_drawRect(ins.overlay, x, y)
	f_drawAnim(ins.bg, x, y)
	f_drawAnim(p.portrait, x, y)
	local title = pg.title ~= '' and pg.title or lesson.name
	f_drawText(ins.title, (ins.title.text:gsub('%%s', title):gsub('%%n', lesson.name)), x, y)
	-- Type the body out at drawspeed frames per character; 0 shows it at once.
	local body = (pg.text:gsub('\\n', '\n'))
	local speed = ins.text.drawspeed
	local shown = #body
	if speed > 0 then
		shown = math.min(#body, math.floor(p.ticks / speed) + 1)
	end
	p.ticks = p.ticks + 1
	f_drawText(ins.text, body, x, y, 'wrap', shown)
	if #lesson.pages > 1 then
		f_drawText(ins.page, (ins.page.text:gsub('%%s', tostring(p.page)):gsub('%%t', tostring(#lesson.pages))), x, y)
	end
	f_drawText(ins.prompt, ins.prompt.text, x, y)
	f_drawAnim(ins.front, x, y)

	-- Pause section keys, sampled every frame so a held button isn't a fresh press.
	local sec = dojo.f_pauseSec()
	if sec == nil then
		return
	end
	player(1)
	local done = f_pressed(p, 'done', sec.menu.done.key, false)
	local back = f_pressed(p, 'cancel', sec.menu.cancel.key, false)
	if p.wait == nil then
		p.wait = 10
	end
	if p.wait > 0 then
		p.wait = p.wait - 1
		return
	end
	if done then
		if shown < #body then
			p.ticks = #body * math.max(speed, 1) -- finish typing first
		elseif p.page < #lesson.pages then
			p.page, p.ticks, p.wait = p.page + 1, 0, 6
			sndPlay(motif.Snd, sec.cursor.move.snd[1], sec.cursor.move.snd[2])
			f_showPage(p, lesson)
		else
			sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			dojo.f_closePages()
		end
	elseif back and p.page > 1 then
		p.page, p.ticks, p.wait = p.page - 1, 0, 6
		sndPlay(motif.Snd, sec.cursor.move.snd[1], sec.cursor.move.snd[2])
		f_showPage(p, lesson)
	end
end

--;========== Input scripts, demos and recording ==========
-- Input scripts: frames:inputs tokens, + joins, _ is none, F/B face-relative.
dojo.t_scriptInputs = {'U', 'D', 'F', 'B', 'a', 'b', 'c', 'x', 'y', 'z', 's', 'd', 'w'}
local t_scriptValid = {}
for _, k in ipairs(dojo.t_scriptInputs) do t_scriptValid[k] = true end
dojo.scriptMaxFrames = 3600

-- Script text to per-frame input sets; nil and a reason if unreadable.
function dojo.f_parseScript(src)
	if type(src) ~= 'string' or src:match('^%s*$') then
		return nil, 'empty'
	end
	local frames = {}
	for tok in (src .. ','):gmatch('([^,]*),') do
		tok = tok:gsub('%s+', '')
		if tok ~= '' then
			local n, inputs = tok:match('^(%d+):(.+)$')
			if n == nil then
				n, inputs = 1, tok
			end
			n = tonumber(n)
			local set = {}
			if inputs ~= '_' then
				for k in (inputs .. '+'):gmatch('([^+]*)%+') do
					-- Case-sensitive: directions U D F B, buttons a b c x y z s d w.
					if not t_scriptValid[k] then
						return nil, 'unknown input "' .. k .. '" in "' .. tok .. '"'
					end
					set[k] = true
				end
			end
			for _ = 1, n, 1 do
				frames[#frames + 1] = set
				if #frames > dojo.scriptMaxFrames then
					return nil, 'longer than ' .. dojo.scriptMaxFrames .. ' frames'
				end
			end
		end
	end
	if #frames == 0 then
		return nil, 'empty'
	end
	return frames
end

-- One running script per side: dojo.scripts[1] the demo, [2] the dummy's.
dojo.scripts = {}

-- Map names are case-insensitive, so directions avoid the d and b buttons.
dojo.t_scriptMapName = {U = 'Up', D = 'Down', F = 'Fwd', B = 'Back'}

local function f_setScriptMaps(pn, set)
	player(pn)
	mapSet('_iksys_dojoScript', set ~= nil and 1 or 0)
	for _, k in ipairs(dojo.t_scriptInputs) do
		mapSet('_iksys_dojoIn' .. (dojo.t_scriptMapName[k] or k), (set ~= nil and set[k]) and 1 or 0)
	end
	player(1)
end

-- distance: a looping dummy script holds an out-of-place action until the dummy is back, then restarts.
function dojo.f_startScript(pn, frames, loop, delay, distance)
	local s = {frames = frames, pos = 1, loop = loop, delay = delay or 0, wait = 0, distance = distance}
	if distance ~= nil then
		-- An action starts at each input frame that follows an idle one.
		s.actionStart = {}
		for i = 1, #frames, 1 do
			if next(frames[i]) ~= nil and (i == 1 or next(frames[i - 1]) == nil) then
				s.actionStart[i] = true
			end
		end
	end
	dojo.scripts[pn] = s
end

-- Distance keeping on or off for a gated script's dummy; off ends any walk.
local function f_scriptWalk(pn, s, on)
	player(pn)
	mapSet('_iksys_dojoDistance', on and s.distance or 0)
	if not on then
		mapSet('_iksys_dojoDirection', 0)
	end
	player(1)
	s.walking = on
end

function dojo.f_stopScript(pn)
	local s = dojo.scripts[pn]
	if s ~= nil then
		dojo.scripts[pn] = nil
		f_setScriptMaps(pn, nil)
		-- Stopped mid walk: the walk was the script's, so it ends with it.
		if s.walking then
			f_scriptWalk(pn, s, false)
		end
	end
end

-- One frame of every running script; a finished demo script moves its demo to its tail.
function dojo.f_scriptTick()
	for pn = 1, 2, 1 do
		local s = dojo.scripts[pn]
		if s ~= nil then
			local gated = s.distance ~= nil
			-- Whether the dummy is in place for a gated action (only the cooperative dummy keeps distance).
			local inPlace = false
			if gated then
				player(pn)
				inPlace = map('_iksys_dojoDummyControl') ~= 0 or map('_iksys_dojoInPlace') ~= 0
				player(1)
			end
			if pn == 2 and dojo.draw ~= nil and dojo.draw.fade > 0 then
				-- A reset fade: press nothing, then start over from the top.
				s.pos, s.wait, s.holding = 1, 0, false
				if gated then f_scriptWalk(pn, s, false) end
				f_setScriptMaps(pn, {})
			elseif s.holding then
				-- Walking back into place; the script starts over once the dummy gets there.
				f_scriptWalk(pn, s, true)
				f_setScriptMaps(pn, {})
				if inPlace then
					s.pos, s.holding = 1, false
				end
			elseif s.wait > 0 then
				s.wait = s.wait - 1
				if gated then f_scriptWalk(pn, s, true) end
				f_setScriptMaps(pn, {})
			elseif s.pos > #s.frames then
				if s.loop then
					s.pos, s.wait = 1, s.delay
					if gated then f_scriptWalk(pn, s, true) end
					f_setScriptMaps(pn, {})
				else
					dojo.f_stopScript(pn)
					if pn == 1 and dojo.demo ~= nil then
						dojo.demo.phase = 'tail'
						dojo.demo.tail = 0
						dojo.demo.neutral = 0
					end
				end
			elseif gated and s.actionStart[s.pos] and not inPlace then
				-- Out of place: hold the script until the dummy is back, then run it from the top.
				s.holding = true
				f_scriptWalk(pn, s, true)
				f_setScriptMaps(pn, {})
			else
				if gated then f_scriptWalk(pn, s, next(s.frames[s.pos]) == nil) end
				f_setScriptMaps(pn, s.frames[s.pos])
				s.pos = s.pos + 1
			end
		end
	end
end

-- Stop the dummy's own movement and jam so it can't fight a script; all: also script, guard, timers.
function dojo.f_dummyIdle(all)
	if all then
		dojo.f_stopScript(2)
	end
	player(2)
	mapSet('_iksys_dojoDummyMode', 0)
	mapSet('_iksys_dojoButtonJam', 0)
	mapSet('_iksys_dojoDistance', 0)
	if all then
		mapSet('_iksys_dojoGuardMode', 0)
		mapSet('_iksys_dojoDirection', 0)
		mapSet('_iksys_dojoJumpDelay', 0)
		mapSet('_iksys_dojoJumpHold', 0)
		mapSet('_iksys_dojoAirJamState', 0)
	end
	player(1)
end

--;---------- Demonstrations ----------
-- Demo: restart, point P1 at an empty slot, play demoscript; done/cancel skips.
dojo.demoSlot = 12 -- MaxPlayerNo, unused by any pad in practice

-- The shield: P1 reads the empty demo slot, and a spare controller (watcher) reads P1's input instead.
dojo.t_watchKeys = {'a', 'b', 'c', 'x', 'y', 'z', 'd', 'w'}
-- Frames after the watcher is pointed at P1 before its buttons are trusted.
dojo.shieldSettle = 4

function dojo.f_shieldOn()
	local ok, orig = pcall(getRemapInput, 1)
	if dojo.shield ~= nil then
		if ok and orig == dojo.demoSlot then
			return
		end
		-- The remap was reset behind the shield's back (a new match): start it over.
		dojo.shield = nil
	end
	local sh = {remap = ok and orig or 1, released = false, settle = dojo.shieldSettle}
	pcall(remapInput, 1, dojo.demoSlot)
	-- Highest controller past P2 with no character on it.
	for w = tonumber(gameOption('Config.Players')) or 0, 3, -1 do
		if not player(w) then
			local okw, wr = pcall(getRemapInput, w)
			if okw and pcall(remapInput, w, sh.remap) then
				sh.watcher, sh.watcherRemap = w, wr
				break
			end
		end
	end
	player(1)
	if sh.watcher == nil and not dojo.watcherWarned then
		dojo.watcherWarned = true
		print('Dojo: no spare controller to read P1 through during a demo (raise Players in config.ini to 3 or more).')
	end
	dojo.shield = sh
end

function dojo.f_shieldOff()
	local sh = dojo.shield
	if sh == nil then
		return
	end
	dojo.shield = nil
	-- A match end already put the remaps back (main.f_restoreInput): nothing of ours to undo.
	local ok, cur = pcall(getRemapInput, 1)
	if ok and cur ~= dojo.demoSlot then
		return
	end
	pcall(remapInput, 1, sh.remap)
	if sh.watcher ~= nil then
		pcall(remapInput, sh.watcher, sh.watcherRemap)
	end
end

-- Whether P1 is holding any of the watched buttons, read through the watcher.
function dojo.f_shieldHeld()
	local sh = dojo.shield
	if sh == nil or sh.watcher == nil then
		return false
	end
	local ok, t = pcall(getInputTime, sh.watcher, dojo.t_watchKeys)
	return ok and type(t) == 'number' and t > 0
end

-- inPlace skips the restart when the pair are already in their start positions.
function dojo.f_startDemo(index, inPlace)
	local lesson = dojo.data.lessons[index]
	if lesson.demoframes == nil then
		local frames, why = dojo.f_parseScript(lesson.demoscript)
		if frames == nil then
			print('Dojo: "' .. lesson.name .. '" has an unreadable demoscript (' .. why .. ').')
			lesson.demoscript = ''
			return false
		end
		lesson.demoframes = frames
	end
	if not inPlace then
		-- Ends any demo already running, handing its remap back, before this one takes P1.
		-- Not a lesson jump, so the run's clock stays shown if it was.
		local shown = dojo.data.displaytimers.totaltimer
		dojo.f_gotoLesson(index, false, true)
		dojo.data.displaytimers.totaltimer = shown
	else
		-- No fade, but set the lesson up again so the dummy restarts with the demo.
		if dojo.pages ~= nil then
			dojo.f_closePages()
		end
		dojo.data.lessons[index].active = false
		dojo.data.active = false
	end
	-- P1's own input goes for the whole demo, fade and wait included.
	dojo.f_shieldOn()
	-- Quiet the dummy until the demo starts, so it begins in step with the script.
	dojo.f_stopScript(2)
	dojo.f_dummyIdle()
	player(2)
	mapSet('_iksys_dojoDirection', 0)
	player(1)
	lesson.pagesSeen, lesson.demoSeen = true, true
	dojo.demo = {lesson = index, phase = 'waiting', tail = 0, neutral = 0, wait = 0}
	if dojo.data ~= nil then
		dojo.data.demoOnlyPlayed = true
	end
	return true
end

-- Called every frame from the match loop while a demo is on.
function dojo.f_demoTick()
	local dm = dojo.demo
	if dm.phase == 'waiting' then
		-- for the restart's fade and reposition to finish; f_beginLesson starts it
		if dojo.draw.fade == 0 and not paused() then
			dm.wait = dm.wait + 1
		end
	elseif dm.phase == 'tail' then
		-- Tail: hand back once P1 stands in neutral for demoNeutralHold frames, or after demoTailMax.
		dm.tail = dm.tail + 1
		if ctrl() and stateNo() == 0 then
			dm.neutral = dm.neutral + 1
		else
			dm.neutral = 0
		end
		if dm.neutral >= dojo.demoNeutralHold or dm.tail >= dojo.demoTailMax then
			if dojo.demoOnly then
				-- demonstrations-only: round again until the player moves on
				dojo.f_startDemo(dm.lesson)
			else
				dojo.f_endDemo(true)
			end
			return
		end
	end
	local sec = dojo.f_pauseSec()
	if dojo.demoOnly then
		-- Demonstrations-only: a fresh press read via the watcher moves on (not while the watcher settles).
		local sh, pressed = dojo.shield, false
		if sh ~= nil and sh.settle > 0 then
			sh.settle = sh.settle - 1
			sh.released = false
		elseif sh ~= nil then
			local held = dojo.f_shieldHeld()
			pressed = held and sh.released
			sh.released = not held
		end
		if pressed then
			if sec ~= nil then
				sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			end
			-- Keep P1 shielded until the press is let go; the Game Tutorial counts moving on as a clear.
			dojo.f_endDemo(false, true)
			if dojo.track == 'game' then
				dojo.f_markCleared(dojo.data.lessons[dm.lesson])
				dojo.selectDirty = true
			end
			if dm.lesson < #dojo.data.lessons then
				dojo.f_gotoLesson(dm.lesson + 1, false, true)
			else
				dojo.f_openSelect()
			end
			return
		end
	elseif sec ~= nil and dm.phase ~= 'waiting' then
		-- Raw UI input: P1's own command input is remapped away for the demo.
		local held = getInput(-1, sec.menu.done.key) or getInput(-1, sec.menu.cancel.key)
		if held and dm.released then
			dojo.f_endDemo(true)
			return
		end
		if not held then
			dm.released = true
		end
	end
end

-- Most frames a waiting demo waits for the pair to settle.
dojo.demoSettleMax = 120

-- Neutral frames needed before a demo ends, and the most frames it waits for them.
dojo.demoNeutralHold = 20
dojo.demoTailMax = 600

-- restart: start the lesson over (false on teardown); keepShield: leave P1 shielded.
function dojo.f_endDemo(restart, keepShield)
	if not keepShield then
		dojo.f_shieldOff()
	end
	local dm = dojo.demo
	if dm == nil then
		return
	end
	dojo.demo = nil
	dojo.f_stopScript(1)
	if restart and dojo.data ~= nil and dojo.data.lessons[dm.lesson] ~= nil then
		-- Not a lesson jump: the run's clock stays shown if it was, and the pages and demo are done.
		local shown = dojo.data.displaytimers.totaltimer
		dojo.f_gotoLesson(dm.lesson, false, true)
		dojo.data.displaytimers.totaltimer = shown
		local l = dojo.data.lessons[dm.lesson]
		l.pagesSeen, l.demoSeen = true, true
	end
end

--;---------- Recording a demo (authoring aid) ----------
-- RecordDemo: the take is printed and saved to save/dojo_demo.txt as a script line.
dojo.recordEnabled = f_bool(dojo.ini.Config.RecordDemo, false)
dojo.recordPath = 'save/dojo_demo.txt'

--;---------- Demonstrations: off, first or only ----------
-- Per kind of lesson (game, chars): first plays a lesson's demo once on entry, then the player has a go;
-- only shows the demos and never hands over. A key left out falls back to the old true | false keys.
dojo.t_demonstrations = {}
for kind, key in pairs({game = 'GameTutorialDemonstrations', chars = 'CharacterGuidesDemonstrations'}) do
	local v = tostring(dojo.ini.Config[key] or ''):lower():match('^%s*(.-)%s*$')
	for _, old in ipairs({key .. 'Only', 'TutorialDemonstrationsOnly'}) do
		local ov = dojo.ini.Config[old]
		if v == '' and ov ~= nil and ov ~= '' then
			v = f_bool(ov, false) and 'only' or 'off'
			print('Dojo: [Config] ' .. old .. ' has been replaced by ' .. key .. ' = off | first | only; please update config.ini.')
		end
	end
	if v ~= 'first' and v ~= 'only' then
		if v ~= '' and f_bool(v, true) then
			print('Dojo: [Config] ' .. key .. ' is off, first or only; "' .. v .. '" is read as off.')
		end
		v = 'off'
	end
	dojo.t_demonstrations[kind] = v
end

-- Frames to script text, merging identical runs; the inverse of f_parseScript.
local function f_scriptText(frames)
	local out, last, run = {}, nil, 0
	for _, set in ipairs(frames) do
		local k = {}
		for _, n in ipairs(dojo.t_scriptInputs) do
			if set[n] then k[#k + 1] = n end
		end
		local s = #k > 0 and table.concat(k, '+') or '_'
		if s == last then
			run = run + 1
		else
			if last ~= nil then out[#out + 1] = run .. ':' .. last end
			last, run = s, 1
		end
	end
	if last ~= nil then out[#out + 1] = run .. ':' .. last end
	return table.concat(out, ', ')
end

-- Frames the countdown before a take lasts (3, 2, 1).
dojo.recordCountdown = 180
-- Script inputs set in one frame reach a character's commands two frames later, so a take samples its
-- first frame that long after the dummy starts; played back, both then line up as they were recorded.
dojo.recordLead = 2

-- pn 1 records P1, pn 2 the dummy. The lesson restarts and, with the pair in place, counts down; then the
-- dummy starts and the take begins. A dummy take swaps controllers from there on. False if it can't start.
function dojo.f_startRecording(pn)
	pn = pn or 1
	dojo.f_cancelRecording()
	if dojo.data == nil or #dojo.data.lessons == 0 then
		return false
	end
	local ct = math.min(dojo.data.currentlesson, #dojo.data.lessons)
	if dojo.f_gotoLesson(ct, false, true) then
		return false
	end
	local lesson = dojo.data.lessons[ct]
	lesson.pagesSeen, lesson.demoSeen = true, true
	-- Against a dummy that acts, the wait before P1's first input is part of the timing and is kept.
	local acts = lesson.dummyscript ~= '' or dojo.t_jumpModes[lesson.dummymode]
		or (lesson.buttonjam ~= nil and lesson.buttonjam ~= 'none')
	-- left: countdown frames to go; lead: frames from the dummy's start to the take's; live: once unpaused.
	dojo.rec = {frames = {}, phase = (pn == 1 and acts) and 'recording' or 'waiting', pn = pn,
		left = dojo.recordCountdown, lead = dojo.recordLead, settle = 0, live = false}
	-- P1's input goes until the take begins; the dummy is still until the countdown is over.
	dojo.f_shieldOn()
	dojo.f_dummyIdle(true)
	return true
end

-- Drop a take without printing it, giving the controllers back.
function dojo.f_cancelRecording()
	local rec = dojo.rec
	dojo.rec = nil
	if rec == nil then
		return
	end
	if rec.lead > 0 then
		dojo.f_shieldOff()
	end
	if rec.remap ~= nil then
		pcall(remapInput, 1, rec.remap[1])
		pcall(remapInput, 2, rec.remap[2])
	end
end

-- restart: after a dummy take, restart the lesson to restore the dummy's settings.
function dojo.f_finishRecording(restart)
	local rec = dojo.rec
	if rec == nil then
		return
	end
	dojo.f_cancelRecording()
	if rec.pn == 2 and restart ~= false and dojo.data ~= nil and #dojo.data.lessons > 0 then
		local ct = math.min(dojo.data.currentlesson, #dojo.data.lessons)
		dojo.f_gotoLesson(ct, false, true)
		dojo.data.lessons[ct].pagesSeen, dojo.data.lessons[ct].demoSeen = true, true
	end
	local f = rec.frames
	-- Trim empty leading/trailing frames and the start press that ended the take.
	while #f > 0 and (next(f[#f]) == nil or f_scriptText({f[#f]}) == '1:s') do
		table.remove(f)
	end
	if #f == 0 then
		print('Dojo: Record Demo stopped with nothing recorded.')
		return
	end
	f[#f + 1] = {}
	local line = (rec.pn == 2 and 'dummyscript = ' or 'demoscript = ') .. f_scriptText(f)
	print('Dojo: recorded ' .. #f .. ' frames:\n' .. line)
	local ok = pcall(main.f_fileWrite, dojo.recordPath, line .. '\n')
	if ok then
		print('Dojo: also written to ' .. dojo.recordPath .. '.')
	end
end

-- Every frame of the match loop, paused or not: pausing is what ends a take.
function dojo.f_recordTick()
	local rec = dojo.rec
	if rec == nil then
		return
	end
	if paused() then
		-- Past the pause it was started from, any pause ends the take.
		if rec.live then
			dojo.f_finishRecording()
		end
		return
	end
	rec.live = true
	if rec.left > 0 then
		-- Count down once the fade is over and both stand (or demoSettleMax); f_beginLesson waits for it.
		if dojo.draw.fade == 0 then
			player(2)
			local idle = stateNo() == 0
			player(1)
			idle = idle and stateNo() == 0
			if rec.left < dojo.recordCountdown or idle or rec.settle >= dojo.demoSettleMax then
				rec.left = rec.left - 1
			else
				rec.settle = rec.settle + 1
			end
		end
		return
	elseif rec.lead > 0 then
		-- The dummy has started: hand the controller over in time for the take's first frame.
		rec.lead = rec.lead - 1
		if rec.lead == 0 then
			dojo.f_shieldOff()
			if rec.pn == 2 then
				local ok1, r1 = pcall(getRemapInput, 1)
				local ok2, r2 = pcall(getRemapInput, 2)
				if ok1 and ok2 then
					rec.remap = {r1, r2}
					pcall(remapInput, 1, r2)
					pcall(remapInput, 2, r1)
				end
			end
		end
		return
	end
	-- What the recorded side holds this frame.
	player(rec.pn)
	local set = {}
	for _, k in ipairs(dojo.t_scriptInputs) do
		local ok, t = pcall(inputTime, k)
		if ok and type(t) == 'number' and t > 0 then
			set[k] = true
		end
	end
	player(1)
	-- With no acting dummy to keep time with, the take starts with the first input, not with dead air.
	if rec.phase == 'waiting' and next(set) ~= nil then
		rec.phase = 'recording'
	end
	if rec.phase == 'recording' then
		rec.frames[#rec.frames + 1] = set
		if #rec.frames >= dojo.scriptMaxFrames then
			dojo.f_finishRecording()
		end
	end
end

--;========== Pause menu items ==========
-- Each row's starting value index, until the first match sets them from the preferences.
for row, i in pairs({tutorialadvancement = 1, tutorialresetonsuccess = 1, tutoriallayout = 1, tutorialhints = 1,
	tutorialtextboxes = 1, tutorialspeedrun = 2, tutorialclearprogress = 1, tutorialclearcharprogress = 1}) do
	if menu[row] == nil then
		menu[row] = i
	end
end

-- Legacy trials* pause itemnames and their tutorial* names.
dojo.t_legacyPauseItems = {
	trialsinstructions = 'tutorialinstructions',
	trialsdemo = 'tutorialdemo',
	trialsrecord = 'tutorialrecord',
	trialsrecorddummy = 'tutorialrecorddummy',
	trialsrestart = 'tutorialrestart',
	trialshints = 'tutorialhints',
	trialschapter = 'tutorialchapter',
	trialslist = 'tutoriallist',
	trialsopts = 'tutorialopts',
	trialsspeedrun = 'tutorialspeedrun',
	nexttrial = 'tutorialnext',
	previoustrial = 'tutorialprevious',
	trialadvancement = 'tutorialadvancement',
	trialresetonsuccess = 'tutorialresetonsuccess',
	trialslayout = 'tutoriallayout',
	trialstextboxes = 'tutorialtextboxes',
	trialsprogress = 'tutorialprogress',
	trialsclearcharprogress = 'tutorialclearcharprogress',
	trialsclearcharconfirm = 'tutorialclearcharconfirm',
	trialsclearprogress = 'tutorialclearprogress',
	trialsclearconfirm = 'tutorialclearconfirm',
}

local function f_renameLegacyPause(sec)
	if type(sec) ~= 'table' or type(sec.menu) ~= 'table' then
		return
	end
	local map = dojo.t_legacyPauseItems
	local function rename(key)
		local parts = main.f_strsplit('_', key)
		local changed = false
		for i, c in ipairs(parts) do
			if map[c] ~= nil then
				parts[i] = map[c]
				changed = true
			end
		end
		return changed and table.concat(parts, '_') or key
	end
	if type(sec.menu.itemname_order) == 'table' then
		-- Keep a row declared under both spellings once (spacers excepted).
		local order, seen = {}, {}
		for _, suffix in ipairs(sec.menu.itemname_order) do
			local new = rename(suffix)
			if new ~= suffix and type(sec.menu.itemname) == 'table' and sec.menu.itemname[new] == nil then
				sec.menu.itemname[new] = sec.menu.itemname[suffix]
			end
			if not seen[new] or new:match('spacer%d*$') then
				seen[new] = true
				table.insert(order, new)
			end
		end
		for i = #sec.menu.itemname_order, 1, -1 do
			sec.menu.itemname_order[i] = nil
		end
		for i, suffix in ipairs(order) do
			sec.menu.itemname_order[i] = suffix
		end
	end
	if type(sec.menu.valuename) == 'table' then
		local moved = {}
		for k, v in pairs(sec.menu.valuename) do
			local item, value = tostring(k):match('^([^_]+)_(.*)$')
			if item ~= nil and map[item] ~= nil then
				moved[map[item] .. '_' .. value] = v
			end
		end
		for k, v in pairs(moved) do
			if sec.menu.valuename[k] == nil then
				sec.menu.valuename[k] = v
			end
		end
	end
end

-- Each option row's values in menu order, with default labels (overridable via menu.valuename).
local t_rowValues = {
	tutorialadvancement = {{'autoadvance', 'Auto-Advance'}, {'repeat', 'Repeat'}},
	tutorialresetonsuccess = {{'enabled', 'Yes'}, {'disabled', 'No'}},
	tutoriallayout = {{'vertical', 'Vertical'}, {'horizontal', 'Horizontal'}},
	tutorialhints = {{'show', 'Show'}, {'hide', 'Hide'}},
	tutorialtextboxes = {{'show', 'Show'}, {'hide', 'Hide'}},
	tutorialspeedrun = {{'enabled', 'On'}, {'disabled', 'Off'}},
	tutorialclearprogress = {{'ready', ''}, {'cleared', 'Cleared'}},
}

-- Value labels from the profile's section; rebuilt per profile.
function dojo.f_menuValueNames()
	local sec = dojo.f_pauseSec(true)
	local names = sec ~= nil and type(sec.menu) == 'table' and sec.menu.valuename or {}
	for row, values in pairs(t_rowValues) do
		menu.t_valuename[row] = {}
		for i, v in ipairs(values) do
			menu.t_valuename[row][i] = {itemname = v[1], displayname = names[row .. '_' .. v[1]] or v[2]}
		end
	end
end

-- Redraw the value shown on the named rows after it changed.
local function f_refreshVardisplay(names)
	for _, v in ipairs(menu.t_vardisplayPointers) do
		if names[v.itemname] then
			v.vardisplay = menu.f_vardisplay(v.itemname)
		end
	end
end

-- Leaves the pause menu the way picking a lesson from the list does.
local function f_leavePause()
	menu.currentMenu[1] = menu.currentMenu[2]
	menu.pauseExitDelay = gameOption('Input.PauseExitDelay')
end

-- Jump to a lesson and leave the pause menu; the fade repositions the pair.
function dojo.f_gotoLesson(index, keepTimer, noMenu)
	if dojo.data == nil or dojo.data.lessons[index] == nil then
		return true
	end
	-- Next / Previous can't enter a locked lesson; a speedrun is exempt.
	if not keepTimer and dojo.f_isLocked(index) then
		return true
	end
	-- End a demo first (demonstrations-only keeps P1 shielded for the next one).
	if dojo.demo ~= nil then
		dojo.f_endDemo(false, dojo.demoOnly)
	end
	-- Close pages left up, or they would own every frame; the new lesson opens its own.
	if dojo.pages ~= nil then
		dojo.f_closePages()
	end
	dojo.f_stopScript(2)
	-- Demonstrations-only: stop the old lesson's dummy settings at the fade out.
	if dojo.demoOnly then
		dojo.f_dummyIdle(true)
	end
	-- Picking a Lesson is what dismisses the select view, wherever it was picked from.
	if dojo.select ~= nil and dojo.select.open then
		dojo.select.open = false
		dojo.f_menuHold(false)
	end
	-- A fresh attempt at the new lesson: nothing carries over from an earlier one.
	dojo.f_restartAttempt(index)
	dojo.data.currentlesson = index
	dojo.data.successlesson = nil
	-- Cancel any banner still up so it can't complete the new lesson.
	dojo.draw.success = 0
	dojo.data.lessons[index].complete = false
	dojo.data.lessons[index].active = false
	-- Entering a lesson starts its repetitions over and shows its pages (and demonstrations-first demo) again.
	dojo.data.lessons[index].repsdone = 0
	dojo.data.lessons[index].pagesSeen = false
	dojo.data.lessons[index].demoSeen = false
	dojo.data.active = false
	dojo.data.allclear = false
	if keepTimer then
		dojo.data.displaytimers.totaltimer = dojo.profile.opts.TotalTimer ~= false
	else
		dojo.data.displaytimers.totaltimer = false
		dojo.data.runValid = false
	end
	dojo.f_armTimers(index, keepTimer)
	dojo.f_startFade()
	dojo.draw.fadetriggered = true
	if not noMenu then
		f_leavePause()
	end
	return false
end

-- Show only the root rows this match offers; a speedrun also holds Advancement at Auto-Advance.
local function f_filterPauseRoot()
	local root = dojo.profile.rootNode
	if root == nil or dojo.profile.rootItems == nil then
		return
	end
	local on = dojo.f_speedrunEnabled()
	local d = dojo.data
	local l = d ~= nil and type(d.lessons) == 'table' and d.lessons[math.min(d.currentlesson or 1, #d.lessons)] or nil
	local items = {}
	for _, item in ipairs(dojo.profile.rootItems) do
		local name, shown = item.itemname, true
		if name == 'tutorialrecord' or name == 'tutorialrecorddummy' then
			shown = dojo.recordEnabled and not dojo.demoOnly
		elseif name == 'tutoriallist' then
			shown = not on
		elseif name == 'tutorialdemo' then
			shown = not dojo.demoOnly and not on and l ~= nil and l.demoscript ~= ''
		elseif name == 'tutorialinstructions' then
			shown = l ~= nil and type(l.pages) == 'table' and #l.pages > 0
		end
		if shown then
			items[#items + 1] = item
		end
	end
	-- Rows changed, so reset the cursor to the top.
	if #items ~= #(root.items or {}) then
		root.item = 1
		root.cursorPosY = 1
		root.moveTxt = 0
	end
	root.items = items
	if root.item > #items then
		root.item = #items
		root.cursorPosY = 1
		root.moveTxt = 0
	end
	if on then
		menu.tutorialadvancement = 1
		if d ~= nil then
			d.autoadvance = true
		end
		f_refreshVardisplay({tutorialadvancement = true})
	end
end

-- Player Preference rows: applied at once and saved to config.ini.
local function f_prefRow(t, item, cursorPosY, moveTxt, sec)
	local name = t.items[item].itemname
	if name == 'tutorialadvancement' and dojo.f_speedrunEnabled() then
		-- Repeat would stall a run, so a speedrun holds Advancement at Auto-Advance.
		return true
	end
	local changed, value = menu.f_valueChanged(t.items[item], sec)
	if not changed then
		return true
	end
	if name == 'tutorialadvancement' then
		if dojo.data ~= nil then
			dojo.data.autoadvance = value == 'autoadvance'
		end
		dojo.f_savePref('Advancement', value)
	elseif name == 'tutoriallayout' then
		dojo.ui.layout = value
		dojo.f_savePref('Layout', value)
	elseif name == 'tutorialresetonsuccess' then
		dojo.ui.resetonsuccess = value == 'enabled'
		dojo.f_savePref('ResetOnSuccess', dojo.ui.resetonsuccess)
	elseif name == 'tutorialhints' then
		dojo.f_savePref('Hints', value == 'show')
	elseif name == 'tutorialtextboxes' then
		dojo.ui.textbox.visible = value == 'show'
		dojo.f_savePref('Textboxes', value)
	end
	return true
end
for _, name in ipairs({'tutorialadvancement', 'tutoriallayout', 'tutorialresetonsuccess', 'tutorialhints', 'tutorialtextboxes'}) do
	menu.t_itemname[name] = f_prefRow
	-- The options screen reads its own table, so the value shows there as well.
	local function f_show()
		return menu.t_valuename[name][menu[name] or 1].displayname
	end
	menu.t_vardisplay[name] = f_show
	options.t_vardisplay[name] = f_show
end

-- Show Instructions: the current lesson's pages again, over the match.
menu.t_itemname['tutorialinstructions'] = function(t, item, cursorPosY, moveTxt, sec)
	if getInput(-1, sec.menu.done.key) and dojo.data ~= nil then
		-- End any demo so the pages get P1's input back (demonstrations-only keeps P1 shielded,
		-- the pages reading through the watcher, and restarts the demo on close).
		local l = dojo.data.lessons[dojo.data.currentlesson]
		if dojo.demo ~= nil and l ~= nil and type(l.pages) == 'table' and #l.pages > 0 then
			dojo.f_endDemo(not dojo.demoOnly, dojo.demoOnly)
			-- Demonstrations-only: the dummy waits out the pages too.
			if dojo.demoOnly then
				dojo.f_dummyIdle(true)
			end
		end
		if dojo.f_openPages(dojo.data.currentlesson) then
			sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			f_leavePause()
		else
			-- this lesson has no pages
			sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
		end
	end
	return true
end

-- Watch Demo: the CPU plays lesson.demoscript (not during a speedrun).
menu.t_itemname['tutorialdemo'] = function(t, item, cursorPosY, moveTxt, sec)
	if getInput(-1, sec.menu.done.key) and dojo.data ~= nil then
		local ct_ = math.min(dojo.data.currentlesson, #dojo.data.lessons)
		local l = dojo.data.lessons[ct_]
		if not dojo.f_speedrunEnabled() and dojo.demo == nil and l ~= nil and l.demoscript ~= '' and dojo.f_startDemo(ct_) then
			sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			f_leavePause()
		else
			sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
		end
	end
	return true
end

-- Record Demo (P1) and Record Dummy (P2); offered only with RecordDemo on.
for name, pn in pairs({tutorialrecord = 1, tutorialrecorddummy = 2}) do
	menu.t_itemname[name] = function(t, item, cursorPosY, moveTxt, sec)
		if getInput(-1, sec.menu.done.key) and dojo.recordEnabled and dojo.data ~= nil and dojo.demo == nil then
			if dojo.f_startRecording(pn) then
				sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
				f_leavePause()
			else
				sndPlay(motif.Snd, sec.cancel.snd[1], sec.cancel.snd[2])
			end
		end
		return true
	end
end

-- Restart, Next and Previous lesson, wrapping round.
for name, step in pairs({tutorialrestart = 0, tutorialnext = 1, tutorialprevious = -1}) do
	menu.t_itemname[name] = function(t, item, cursorPosY, moveTxt, sec)
		if getInput(-1, sec.menu.done.key) and dojo.data ~= nil and #dojo.data.lessons > 0 then
			sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			local n, cur = #dojo.data.lessons, dojo.data.currentlesson
			if step == 0 then
				-- Past the last lesson (all clear), Restart means the last one.
				cur = math.min(cur, n)
			end
			return dojo.f_gotoLesson((cur - 1 + step) % n + 1)
		end
		return true
	end
end

-- Speedrun: on starts a run at once; not in demonstrations-only or a mixed-cast Game Tutorial.
menu.t_itemname['tutorialspeedrun'] = function(t, item, cursorPosY, moveTxt, sec)
	if dojo.demoOnly then
		return true
	end
	if dojo.track == 'game' then
		local p1, p2, stage = nil, nil, nil
		for i, l in ipairs(dojo.f_lessonsFor(nil)) do
			local a, b, c = dojo.f_gameCast(l)
			if i == 1 then
				p1, p2, stage = a, b, c
			elseif a ~= p1 or b ~= p2 or c ~= stage then
				return true
			end
		end
	end
	local changed, value = menu.f_valueChanged(t.items[item], sec)
	if changed then
		menu.tutorialspeedrun = value == "enabled" and 1 or 2
		f_filterPauseRoot()
		f_refreshVardisplay({tutorialspeedrun = true})
		if value == "enabled" then
			dojo.f_startSpeedrun()
			f_leavePause()
			return false
		end
	end
	return true
end
-- On/Off plus the character's best run, if any.
local function f_speedrunVardisplay()
	local label = menu.t_valuename.tutorialspeedrun[menu.tutorialspeedrun or 2].displayname
	local rec = dojo.f_record(nil)
	if rec ~= nil and rec.besttime ~= nil then
		label = label .. '  ' .. f_clock(rec.besttime)
	end
	return label
end
menu.t_vardisplay['tutorialspeedrun'] = f_speedrunVardisplay
options.t_vardisplay['tutorialspeedrun'] = f_speedrunVardisplay

-- Clear Progress (all) and Clear Character Progress (P1's), each behind a Yes / No confirm.
local t_clears = {
	{
		row = 'tutorialclearprogress',
		confirm = 'tutorialclearconfirm',
		yes = 'Yes, Erase Everything',
		no = 'No',
		run = function()
			dojo.profile.progress = dojo.f_loadProgress(dojo.profile, true)
			f_saveProgress()
			dojo.selectDirty = true
			return true
		end,
	},
	{
		row = 'tutorialclearcharprogress',
		confirm = 'tutorialclearcharconfirm',
		yes = 'Yes, Erase This Character',
		no = 'No',
		-- P1's character; nothing to acknowledge when it can't be resolved.
		run = function()
			local key = dojo.f_charKey()
			if key == nil then
				return false
			end
			dojo.profile.progress.chars[key] = nil
			f_saveProgress()
			dojo.selectDirty = true
			return true
		end,
	},
}

local t_clearRows = {}
for _, c in ipairs(t_clears) do
	t_clearRows[c.row] = c
	local function f_clearVardisplay()
		return menu.t_valuename.tutorialclearprogress[menu[c.row] or 1].displayname
	end
	menu.t_vardisplay[c.row] = f_clearVardisplay
	menu.t_vardisplay[c.confirm] = f_clearVardisplay
	menu.t_itemname[c.confirm] = function(t, item, cursorPosY, moveTxt, sec)
		if getInput(-1, sec.menu.done.key) then
			sndPlay(motif.Snd, sec.cursor.done.snd[1], sec.cursor.done.snd[2])
			if c.run() then
				menu[c.row] = 2
				f_refreshVardisplay({[c.row] = true, [c.confirm] = true})
			end
		end
		-- Stay on the row so "Cleared" is visible.
		return true
	end
end

-- A clear row's submenu, left empty in the section, gets its Yes / No rows.
local function f_fillClearConfirm(tbl)
	if type(tbl) ~= 'table' or type(tbl.submenu) ~= 'table' then
		return
	end
	for name, sub in pairs(tbl.submenu) do
		if type(sub) == 'table' then
			local c = t_clearRows[name]
			if c ~= nil and type(sub.items) == 'table' and #sub.items == 0 then
				sub.items[1] = {itemname = c.confirm, displayname = c.yes, paramname = c.confirm,
					vardisplay = menu.f_vardisplay(c.confirm), selected = false}
				sub.items[2] = {itemname = 'back', displayname = c.no, paramname = 'back', vardisplay = '', selected = false}
				table.insert(menu.t_vardisplayPointers, sub.items[1])
			end
			f_fillClearConfirm(sub)
		end
	end
end

-- Wrap menu.f_init so opening the pause menu refilters its root items.
local f_menuInit = menu.f_init
function menu.f_init(...)
	if dojo.f_inMode() then
		f_filterPauseRoot()
	end
	if f_menuInit ~= nil then
		return f_menuInit(...)
	end
end

local f_menuStart = menu.f_start
function menu.f_start(...)
	if f_menuStart ~= nil then
		f_menuStart(...)
	end
	for _, v in ipairs(menu.t_menus or {}) do
		f_fillClearConfirm(menu[v.id])
	end
end

-- First fight frame: reset rows to the preferences, filter the root rows and rest the dummy.
function dojo.f_resetPauseMenu()
	menu.tutorialadvancement = tostring(dojo.profile.opts.Advancement or 'autoadvance'):lower() == 'autoadvance' and 1 or 2
	menu.tutorialresetonsuccess = dojo.ui.resetonsuccess == true and 1 or 2
	menu.tutoriallayout = dojo.ui.layout == 'vertical' and 1 or 2
	menu.tutorialtextboxes = dojo.ui.textbox.visible == true and 1 or 2
	menu.tutorialhints = f_bool(dojo.profile.opts.Hints, true) and 1 or 2
	menu.tutorialclearprogress = 1
	menu.tutorialclearcharprogress = 1
	f_refreshVardisplay({tutorialadvancement = true, tutorialresetonsuccess = true, tutoriallayout = true,
		tutorialtextboxes = true, tutorialhints = true, tutorialspeedrun = true, tutorialclearprogress = true,
		tutorialclearconfirm = true, tutorialclearcharprogress = true, tutorialclearcharconfirm = true})
	f_filterPauseRoot()
	player(2)
	setAILevel(0)
	mapSet('_iksys_dojoDummyControl', 0)
	mapSet('_iksys_dojoDummyMode', 0)
	mapSet('_iksys_dojoGuardMode', 0)
	mapSet('_iksys_dojoFallRecovery', 0)
	mapSet('_iksys_dojoDistance', 0)
	mapSet('_iksys_dojoButtonJam', 0)
	mapSet('_iksys_dojoReposition', 0)
	mapSet('_iksys_dojoSetLife', lifeMax())
	player(1)
	mapSet('_iksys_dojoSetLife', lifeMax())
end

--;========== Startup ==========
-- Loading: legacy renames and value labels, profile builds, lesson files, then hooks and menu entries.
f_renameLegacyPause(motif.pause_menu ~= nil and motif.pause_menu.trials_pause_menu or nil)
-- RecordDemo off: drop the Record rows before the engine builds the pause menus from itemname_order.
if not dojo.recordEnabled and motif.pause_menu ~= nil then
	for _, p in pairs(dojo.t_profiles) do
		local sec = motif.pause_menu[p.pauseSection]
		local order = type(sec) == 'table' and type(sec.menu) == 'table' and sec.menu.itemname_order or nil
		for i = type(order) == 'table' and #order or 0, 1, -1 do
			for _, c in ipairs(main.f_strsplit('_', order[i])) do
				if c == 'tutorialrecord' or c == 'tutorialrecorddummy' then
					table.remove(order, i)
					break
				end
			end
		end
	end
end
dojo.f_menuValueNames()

-- Build every enabled profile.
for _, id in ipairs(dojo.t_profileOrder) do
	local p = dojo.t_profiles[id]
	if p.enabled then
		dojo.f_buildProfile(p)
	end
end

-- Character tracks: read each char def's <charKey> lesson file.
for _, id in ipairs(dojo.t_profileOrder) do
	local p = dojo.t_profiles[id]
	if p.enabled then
		dojo.f_useProfile(p)
		local pattern = '^%s*' .. p.charKey .. '%s*='
		for row = 1, #main.t_selChars, 1 do
			local c = main.t_selChars[row]
			local file = ""
			if c.def ~= nil then
				local ok, deffile = pcall(loadText, c.def)
				if ok and type(deffile) == 'string' then
					for line in deffile:gmatch("([^\r\n]*)[\r\n]?") do
						line = line:gsub('%s*;.*$', '')
						if line:lower():match(pattern) then
							file = c.dir .. line:match('=%s*(.-)%s*$')
							break
						end
					end
				end
			end
			c[p.charKey .. 'def'] = file
			if file ~= "" then
				local res = dojo.f_parseFile(file, 'char', tostring(c.name))
				c[p.dataField] = res ~= nil and res.lessons or {}
			end
		end
	end
end

-- System track: SystemTutorial lesson files (tutorial profile only).
dojo.systemLessons = {}
if dojo.t_profiles.tutorial.enabled then
	dojo.f_useProfile(dojo.t_profiles.tutorial)
	local list = dojo.ini.Config.SystemTutorial
	-- loadIni may already have split a comma list into a table.
	if type(list) == 'table' then
		list = table.concat(list, ',')
	end
	if type(list) == 'string' then
		for _, p in ipairs(main.f_strsplit(',', list)) do
			p = p:gsub('\\', '/'):match('^%s*(.-)%s*$')
			if p ~= '' then
				local res = main.f_fileExists(p) and dojo.f_parseFile(p, 'system', p) or nil
				if res == nil then
					print('Dojo: SystemTutorial file ' .. p .. ' could not be read; it is skipped.')
				else
					for _, l in ipairs(res.lessons) do
						dojo.systemLessons[#dojo.systemLessons + 1] = l
					end
				end
			end
		end
	end
end

-- Each enabled profile's game mode runs the same per-frame loop.
for _, id in ipairs(dojo.t_profileOrder) do
	local p = dojo.t_profiles[id]
	if p.enabled then
		hook.add("loop#" .. p.gamemode, "f_dojoMatchLoop", dojo.f_matchLoop)
	end
end
-- Register enabled tracks; hide disabled ones with an unlock that's never true.
for id, t in pairs(dojo.t_tracks) do
	for _, name in ipairs({t.itemname, t.legacy}) do
		if t.enabled then
			main.t_itemname[name] = function() return f_enterTrack(id) end
		else
			main.t_unlockLua.modes[name] = 'false'
		end
	end
end
-- Put the first entry's profile in force; Trials is the default until then.
if dojo.t_profiles.trials.enabled then
	dojo.f_useProfile(dojo.t_profiles.trials)
elseif dojo.t_profiles.tutorial.enabled then
	dojo.f_useProfile(dojo.t_profiles.tutorial)
end
hook.add("start.f_selectScreen", "f_dojoSelectScreen", dojo.f_selectScreen)
hook.add("menu.menu.loop", "f_dojoListClosedCheck", dojo.f_listClosedCheck)
-- Runs once selection settles, before the fight loads (listdisplay = select).
hook.add("start.f_selectReset", "f_dojoSpeedrunReset", function()
	dojo.f_cancelRecording()
	dojo.f_endDemo(false)
	-- Leaving for character select ends the speedrun.
	menu.tutorialspeedrun = 2
	f_filterPauseRoot()
	f_refreshVardisplay({tutorialspeedrun = true})
	dojo.f_restoreSelect()
end)
hook.add("launchFight", "f_dojoPreFightMenu", function()
	dojo.f_preFightMenu()
end)
