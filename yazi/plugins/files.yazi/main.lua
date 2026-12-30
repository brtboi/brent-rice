-- File operations with undo (keymap.toml):
--   plugin files -- paste        paste what c / x yanked (v, Ctrl+V)
--   plugin files -- trash        to the trash bin (d)
--   plugin files -- undo / redo  Ctrl+Z / Ctrl+Y
--   plugin files -- drag DIR     Alt+arrows: carry the hovered (or selected) files around
--
-- Undo covers what this plugin does: pastes, trashing and drags (renames,
-- new files and permanent deletes are yazi's own and can't be undone). The
-- history lasts for this yazi session.
--
-- Dragging, like holding a file in a graphical file manager: the first
-- Alt+arrow picks up the hovered file (or the selection). Alt+Up/Down moves
-- the cursor to a folder, Alt+Right drops the files into it (and follows
-- them in), Alt+Left moves them up to the parent folder. You keep holding
-- them until you move the cursor some other way.

local HOME = os.getenv("HOME") or ""
local TRASH = HOME .. "/.local/share/Trash"

local function notify(content, level)
	ya.notify { title = "Files", content = content, timeout = 3, level = level or "info" }
end

-- ---------------------------------------------------------------- state

local get = ya.sync(function(st, key) return st[key] end)
local set = ya.sync(function(st, key, value) st[key] = value end)

local push_undo = ya.sync(function(st, op)
	st.undo = st.undo or {}
	st.undo[#st.undo + 1] = op
	st.redo = {}
end)

-- Take the last op off one stack (undo/redo) and put it on the other.
local shift = ya.sync(function(st, from, to)
	st[from] = st[from] or {}
	st[to] = st[to] or {}
	local op = table.remove(st[from])
	if op then st[to][#st[to] + 1] = op end
	return op
end)

local view = ya.sync(function()
	local cur = cx.active.current
	local h = cur.hovered
	local sel = {}
	for _, u in pairs(cx.active.selected) do sel[#sel + 1] = tostring(u) end
	local files, cursor = {}, cur.cursor + 1
	for i = math.max(1, cursor - 1), math.min(#cur.files, cursor + 1) do
		files[i - cursor] = tostring(cur.files[i].url)
	end
	return {
		cwd = tostring(cur.cwd),
		hovered = h and tostring(h.url) or nil,
		hovered_dir = h and h.cha.is_dir or false,
		selected = sel,
		prev = files[-1],
		next = files[1],
	}
end)

local yanked = ya.sync(function()
	local urls = {}
	-- Items are Files (older yazi: Urls).
	for _, u in pairs(cx.yanked) do
		local ok, url = pcall(function() return u.url end)
		urls[#urls + 1] = tostring(ok and url or u)
	end
	return urls, cx.yanked.is_cut
end)

-- ---------------------------------------------------------------- files

local function name_of(path) return path:match("([^/]+)/*$") end
local function parent_of(path) return path:match("^(.*)/[^/]+/*$") or "/" end
local function join(dir, name) return (dir == "/" and "" or dir) .. "/" .. name end
local function exists(path) return fs.cha(Url(path), false) ~= nil end

local function run(cmd, args)
	local out, err = Command(cmd):arg(args):stderr(Command.PIPED):output()
	if not out then return false, tostring(err) end
	if not out.status.success then return false, out.stderr end
	return true
end

-- Move, also across filesystems. Never overwrites.
local function move(from, to)
	if exists(to) then return false, name_of(to) .. " already exists there" end
	if fs.rename(Url(from), Url(to)) then return true end
	return run("mv", { "-n", "--", from, to })
end

local function copy(from, to)
	if exists(to) then return false, name_of(to) .. " already exists there" end
	return run("cp", { "-a", "--", from, to })
end

-- A free name in `dir` for `name` (yazi's "name_1" style). fs.unique()
-- reserves it by creating an empty file / folder; that's removed again so
-- the copy or move can take its place.
local function free(dir, name, is_dir)
	local url = fs.unique(is_dir and "dir" or "file", Url(join(dir, name)))
	if not url then return nil end
	fs.remove(is_dir and "dir" or "file", url)
	return tostring(url)
end

-- The freedesktop trash: files/NAME plus info/NAME.trashinfo. Always the
-- home trash, moving across drives if need be.
local function encode(path)
	return (path:gsub("[^%w/%._~%-]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function trash(path)
	fs.create("dir_all", Url(TRASH .. "/files"))
	fs.create("dir_all", Url(TRASH .. "/info"))
	local orig, n = name_of(path), 1
	local name = orig
	while exists(TRASH .. "/files/" .. name) or exists(TRASH .. "/info/" .. name .. ".trashinfo") do
		n = n + 1
		name = orig .. "." .. n
	end
	local info = TRASH .. "/info/" .. name .. ".trashinfo"
	local ok = fs.write(Url(info), string.format("[Trash Info]\nPath=%s\nDeletionDate=%s\n",
		encode(path), os.date("%Y-%m-%dT%H:%M:%S")))
	if not ok then return nil end
	if not move(path, TRASH .. "/files/" .. name) then
		fs.remove("file", Url(info))
		return nil
	end
	return { from = path, to = TRASH .. "/files/" .. name, info = info }
end

local function untrash(step)
	local ok, err = move(step.to, step.from)
	if ok then fs.remove("file", Url(step.info)) end
	return ok, err
end

local function reveal(path)
	if path then ya.emit("reveal", { path, raw = true }) end
end

-- ---------------------------------------------------------------- undo

-- Apply an op forwards (redo) or backwards (undo). Returns a path to show.
local function apply(op, forward)
	local shown, failed = nil, nil
	for i = 1, #op.steps do
		local s = op.steps[forward and i or #op.steps + 1 - i]
		local ok, err = true, nil
		if op.kind == "move" then
			if forward then ok, err = move(s.from, s.to) else ok, err = move(s.to, s.from) end
			shown = forward and s.to or s.from
		elseif op.kind == "copy" then
			if forward then
				ok, err = copy(s.from, s.to)
				shown = s.to
			else
				local t = trash(s.to)
				ok, err = t ~= nil, "couldn't trash " .. name_of(s.to)
				if t then s.trashed = t end
				shown = s.from
			end
		elseif op.kind == "trash" then
			if forward then
				local t = trash(s.from)
				ok, err = t ~= nil, "couldn't trash " .. name_of(s.from)
				if t then s.to, s.info = t.to, t.info end
				shown = parent_of(s.from)
			else
				ok, err = untrash(s)
				shown = s.from
			end
		end
		if not ok then failed = err end
	end
	return shown, failed
end

local function history(from, to, verb)
	local op = shift(from, to)
	if not op then return notify("Nothing to " .. verb) end
	local shown, failed = apply(op, from == "redo")
	if failed then notify(verb .. ": " .. failed, "warn") end
	reveal(shown)
	notify(verb:gsub("^%l", string.upper) .. ": " .. op.desc)
end

-- ---------------------------------------------------------------- actions

local function paste()
	local urls, is_cut = yanked()
	if #urls == 0 then return notify("Nothing copied or cut") end
	local cwd = view().cwd
	local steps, last, failed = {}, nil, nil
	for _, from in ipairs(urls) do
		local is_dir = (fs.cha(Url(from), false) or {}).is_dir
		local to = join(cwd, name_of(from))
		if is_cut and from == to then goto continue end
		if exists(to) then to = free(cwd, name_of(from), is_dir) end
		if not to then failed = "no free name for " .. name_of(from) goto continue end
		local ok, err
		if is_cut then ok, err = move(from, to) else ok, err = copy(from, to) end
		if ok then
			steps[#steps + 1] = { from = from, to = to }
			last = to
		else
			failed = err
		end
		::continue::
	end
	if is_cut then ya.emit("unyank", {}) end
	if #steps > 0 then
		push_undo {
			kind = is_cut and "move" or "copy",
			steps = steps,
			desc = (is_cut and "move " or "copy ") .. (#steps == 1 and name_of(steps[1].to) or #steps .. " items"),
		}
		reveal(last)
	end
	if failed then notify(failed, "warn") end
end

local function trash_selected()
	local v = view()
	local paths = #v.selected > 0 and v.selected or { v.hovered }
	if #paths == 0 or not paths[1] then return end
	local steps, failed = {}, nil
	for _, p in ipairs(paths) do
		local t = trash(p)
		if t then steps[#steps + 1] = t else failed = p end
	end
	if #v.selected > 0 then ya.emit("escape", { select = true }) end
	if #steps > 0 then
		push_undo {
			kind = "trash",
			steps = steps,
			desc = "trash " .. (#steps == 1 and name_of(steps[1].from) or #steps .. " items"),
		}
	end
	-- Can't move it into the home trash (another drive, no permission).
	if failed then notify("Couldn't trash " .. name_of(failed) .. " (D deletes it for good)", "warn") end
end

local function drag(dir)
	local v = view()
	if not v.hovered then return end

	-- A new hold unless the cursor is where the last drag left it.
	local held = get("held")
	if not held or get("expect") ~= v.hovered then
		held = #v.selected > 0 and v.selected or { v.hovered }
		set("held", held)
		notify((#held == 1 and name_of(held[1]) or #held .. " items")
			.. " picked up: Alt+↑/↓ to a folder, Alt+→ drops in, Alt+← moves up")
		if #v.selected > 0 then ya.emit("escape", { select = true }) end
	end

	if dir == "up" or dir == "down" then
		local target = dir == "up" and v.prev or v.next
		if target then
			ya.emit("arrow", { dir == "up" and -1 or 1 })
			set("expect", target)
		end
		return
	end

	local dest
	if dir == "right" then
		if not v.hovered_dir then return notify("Move the cursor onto a folder first (Alt+↑/↓)") end
		for _, h in ipairs(held) do
			if h == v.hovered then return notify("Move the cursor onto another folder first (Alt+↑/↓)") end
		end
		dest = v.hovered
	else
		if v.cwd == "/" then return end
		dest = parent_of(v.cwd)
	end

	local steps, now, failed = {}, {}, nil
	for _, from in ipairs(held) do
		local to = join(dest, name_of(from))
		local ok, err = move(from, to)
		if ok then
			steps[#steps + 1] = { from = from, to = to }
			now[#now + 1] = to
		else
			failed = err
			now[#now + 1] = from
		end
	end
	if failed then notify(failed, "warn") end
	if #steps == 0 then return end

	push_undo {
		kind = "move",
		steps = steps,
		desc = "move " .. (#steps == 1 and name_of(steps[1].to) or #steps .. " items")
			.. " to " .. name_of(dest),
	}
	set("held", now)
	set("expect", steps[1].to)
	reveal(steps[1].to)
end

local function main(job)
	local action = job.args[1]
	if action == "paste" then
		paste()
	elseif action == "trash" then
		trash_selected()
	elseif action == "undo" then
		history("undo", "redo", "undo")
	elseif action == "redo" then
		history("redo", "undo", "redo")
	elseif action == "drag" then
		drag(job.args[2])
	end
end

return {
	entry = function(_, job)
		local ok, err = pcall(main, job)
		if not ok then notify(tostring(err), "error") end
	end,
}
