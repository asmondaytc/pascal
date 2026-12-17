-- mod-version:3
-- =============================================================================
--  pascalkit.lua — Free Pascal build / run / debug for Lite XL      (pascalkit)
-- =============================================================================
--  Install: symlink into ~/.config/lite-xl/plugins/
--  The build/debug tool is tools/pkgdb (also symlinked as ~/bin/pkgdb).
--
--  These are the editor keys. Inside the running game, F5 and F9 are still
--  save and load. Borland's F9 / Ctrl+F9 / F7 / F8 (make, run, step into,
--  step over) are not bound: there is no in-editor step. The keys match
--  nasmkit, and each command only runs when the current file is Pascal or
--  sits in a project that has a pascalkit file, so the two kits share a key
--  without taking it from each other.
--
--    F7        pascalkit:build              compile (make, in a project)
--    F5        pascalkit:run                build, then run in a terminal
--    F9        pascalkit:debug-edb          build, then edb. F8 breakpoints
--                                           are copied as code addresses
--                                           (in edb: Ctrl+G, paste, F2)
--    Shift+F9  pascalkit:debug-gdb          build, then tools/pkgdb -t
--                                           (gdb) in a terminal, stopped
--                                           at the F8 breakpoints
--    Ctrl+F7   pascalkit:show-log           the last build's full output
--    F8        pascalkit:toggle-breakpoint
--    F4        pascalkit:next-diagnostic
--    Shift+F4  pascalkit:previous-diagnostic
--
--  On a failed build the cursor jumps to the first error (file(line,col)).
--  Every error and warning gets a wavy underline and a gutter bar. The
--  status bar shows the message while the caret is on that line, and so
--  does hovering the line number. Marks follow inserted and deleted lines
--  and are replaced by the next build.
--
--  A project is a directory with a "pascalkit" file:
--    program = bin/iso
--    build   = make
--  A lone program, with no project above it, is compiled with
--  fpc -g -Mobjfpc -Sh. The game needs the Makefile (SDL units and -g).
--
--  Settings (put in ~/.config/lite-xl/init.lua to override):
--    config.plugins.pascalkit.root = "/path/to/pascal"   (found by itself:
--                                    $PASCALKIT_HOME, this plugin's tree,
--                                    ~/development/pascal)
--    config.plugins.pascalkit.terminal = { "xfce4-terminal", "-x" }
--    config.plugins.pascalkit.build_on_save = true   (default false)
-- =============================================================================
local core    = require "core"
local command = require "core.command"
local keymap  = require "core.keymap"
local config  = require "core.config"
local common  = require "core.common"
local style   = require "core.style"
local Doc     = require "core.doc"
local DocView = require "core.docview"
local StatusView = require "core.statusview"

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- where the kit lives: the tools/pkgdb next to this plugin, or a checkout
local function plugin_tree_root()
  local ok, root = pcall(function()
    local src = debug.getinfo(1, "S").source or ""
    if src:sub(1, 1) ~= "@" then return nil end
    local q = shell_quote(src:sub(2))
    local p = io.popen("readlink -f " .. q .. " 2>/dev/null")
    if not p then return nil end
    local real = p:read("*l") or ""
    p:close()
    return real:match("^(.*)/editor/lite%-xl/pascalkit%.lua$")
  end)
  if ok then return root end
end

local function find_root()
  local home = os.getenv("HOME") or ""
  local candidates = {
    os.getenv("PASCALKIT_HOME") or "",
    plugin_tree_root() or "",
    home .. "/development/pascal",
    home .. "/.local/share/pascalkit",
    "/usr/local/share/pascalkit",
    "/usr/share/pascalkit",
  }
  for _, dir in ipairs(candidates) do
    if dir ~= "" and system.get_file_info(dir .. "/tools/pkgdb") then return dir end
  end
  return home .. "/development/pascal"
end

config.plugins.pascalkit = common.merge({
  root     = find_root(),
  terminal = { "xfce4-terminal", "-x" },
  build_on_save = false,
  build_on_save_delay = 0.3,
}, config.plugins.pascalkit)

local function cfg() return config.plugins.pascalkit end

-- --------------------------------------------------------------- helpers ---
local log_path = USERDIR .. PATHSEP .. "pascalkit_last_build.log"
local children = {}

local function pascal_source(path)
  return path and (path:match("%.pas$") or path:match("%.pp$")
    or path:match("%.lpr$") or path:match("%.dpr$") or path:match("%.inc$"))
end

local function assembly_source(path)
  return path and (path:match("%.asm$") or path:match("%.s$") or path:match("%.mac$"))
end

-- directory of the pascalkit file above path, or nil
local function project_dir(path)
  if not path or path == "" then return nil end
  local info = system.get_file_info(path)
  local d = path
  if not info or info.type ~= "dir" then d = common.dirname(path) end
  while d and d ~= "" do
    local i = system.get_file_info(d .. PATHSEP .. "pascalkit")
    if i and i.type == "file" then return d end
    local up = common.dirname(d)
    if not up or up == d then return nil end
    d = up
  end
end

-- true when this key should run pascalkit rather than fall through to nasmkit
local function is_pascal_context()
  local doc = core.active_view and core.active_view.doc
  local path = doc and doc.abs_filename
  if not path or assembly_source(path) then return false end
  if path:match("%.pas$") or path:match("%.pp$") or path:match("%.lpr$") or path:match("%.dpr$") then
    return true
  end
  if path:match("%.inc$") then return project_dir(path) ~= nil end
  return project_dir(path) ~= nil
end

local function current_file()
  local view = core.active_view
  local doc = view and view.doc
  if not (doc and doc.abs_filename) then
    core.error("pascalkit: current view is not a saved file")
    return nil
  end
  return doc
end

local function save_all_dirty()
  for _, doc in ipairs(core.docs) do
    if doc.abs_filename and doc:is_dirty() then doc:save() end
  end
end

local function launch(cmd, cwd)
  local ok, proc = pcall(process.start, cmd, { cwd = cwd, detach = true })
  if not ok then
    core.error("pascalkit: could not start %s: %s", cmd[1], tostring(proc))
    return
  end
  table.insert(children, proc)
  for i = #children, 1, -1 do
    if not children[i]:running() then table.remove(children, i) end
  end
end

local function in_terminal(shell_cmd, cwd)
  local cmd = {}
  for _, a in ipairs(cfg().terminal) do table.insert(cmd, a) end
  table.insert(cmd, "sh")
  table.insert(cmd, "-c")
  table.insert(cmd, shell_cmd)
  launch(cmd, cwd)
end

local function abs_path(path, dir)
  if not path or path == "" then return path end
  if path:sub(1, 1) ~= "/" then path = (dir or ".") .. PATHSEP .. path end
  return system.absolute_path(path) or path
end

local function marker(output, key)
  local v
  local pat = "^" .. key .. ": (.+)$"
  for line in output:gmatch("[^\n]+") do
    local x = line:match(pat)
    if x then v = x end
  end
  return v
end

-- =============================================================================
--  Diagnostics. Free Pascal prints:  path(line,col) Error: message
-- =============================================================================
-- diags[abs_path] = { { line, col, severity = "error"|"warning", msg, source }, ... }
local diags = {}
local diag_order = {}

local severity_of = {
  Error = "error", Fatal = "error",
  Warning = "warning", Note = "warning", Hint = "warning",
}

local function skip_message(msg)
  return msg:match("^There were %d+") or msg:match("^There was %d+")
end

-- list in output order, and the set of files this build compiled
local function parse_diagnostics(output, dir)
  local list, assembled, seen = {}, {}, {}
  local source
  local function add(file, line, col, severity, msg, own)
    local key = file .. ":" .. line .. ":" .. msg
    if seen[key] then return end
    seen[key] = true
    table.insert(list, {
      file = file, line = line, col = col, severity = severity, msg = msg, source = own,
    })
  end
  for text in output:gmatch("[^\n]+") do
    local compiling = text:match("^Compiling%s+(.-)%s*$")
    if compiling then
      source = abs_path(compiling, dir)
      assembled[source] = true
    else
      local path, line, col, kind, msg =
        text:match("^(.-)%((%d+),(%d+)%)%s+(%a+):%s*(.*)$")
      if not path then
        path, line, kind, msg = text:match("^(.-)%((%d+)%)%s+(%a+):%s*(.*)$")
        col = nil
      end
      local severity = path and path ~= "" and severity_of[kind] or nil
      if severity and not skip_message(msg) then
        local file = abs_path(path, dir)
        add(file, tonumber(line), col and tonumber(col) or nil, severity, msg, source or file)
      else
        -- ld:  path:line: undefined reference to `x'
        local lpath, lline, lmsg = text:match("^(.-):(%d+):%s*(.*)$")
        if lpath and lpath ~= "" and lmsg then
          local lsev, show = nil, lmsg
          if lmsg:match("^[Ww]arning:%s*") then
            lsev, show = "warning", lmsg:gsub("^[Ww]arning:%s*", "")
          elseif lmsg:match("[Uu]ndefined reference") or lmsg:match("[Uu]ndefined symbol")
              or lmsg:match("^[Ee]rror") or lmsg:match("^[Ff]atal") then
            lsev, show = "error", lmsg:gsub("^[Ee]rror:%s*", ""):gsub("^[Ff]atal:%s*", "")
          end
          if lsev then
            add(abs_path(lpath, dir), tonumber(lline), nil, lsev, show, source)
          end
        end
      end
    end
  end
  return list, assembled
end

-- A warning from a unit this build did not compile again is still true.
local function set_diagnostics(list, assembled)
  local keep = {}
  for _, d in ipairs(diag_order) do
    if d.severity == "warning" and d.source and not assembled[d.source] then
      table.insert(keep, d)
    end
  end
  diags, diag_order = {}, {}
  local function add(d)
    diags[d.file] = diags[d.file] or {}
    table.insert(diags[d.file], d)
    table.insert(diag_order, d)
  end
  for _, d in ipairs(list) do add(d) end
  for _, d in ipairs(keep) do add(d) end
  core.redraw = true
end

local function clear_diagnostics()
  diags, diag_order = {}, {}
  core.redraw = true
end

local function count_diagnostics()
  local e, w = 0, 0
  for _, d in ipairs(diag_order) do
    if d.severity == "error" then e = e + 1 else w = w + 1 end
  end
  return e, w
end

local function line_diagnostics(file, line)
  local list = file and diags[file]
  if not list then return nil end
  local res
  for _, d in ipairs(list) do
    if d.line == line then
      res = res or {}
      table.insert(res, d)
    end
  end
  if res then table.sort(res, function(a, b) return a.severity < b.severity end) end
  return res
end

local function severity_color(sev)
  return sev == "error" and style.error or style.warn
end

local function diagnostic_text(list)
  local parts = {}
  for _, d in ipairs(list) do table.insert(parts, d.severity .. ": " .. d.msg) end
  local s = table.concat(parts, "  |  ")
  if #s > 200 then s = s:sub(1, 197) .. "..." end
  return s
end

local function open_at(path, line, col)
  local ok, doc = pcall(core.open_doc, path)
  if not ok then return false end
  local dv = core.root_view:open_doc(doc)
  line = common.clamp(line, 1, #doc.lines)
  local text = doc.lines[line] or ""
  col = common.clamp(col or 1, 1, math.max(1, #text))
  doc:set_selection(line, col)
  dv:scroll_to_line(line, true, true)
  return true
end

local function jump_to_first_error()
  for _, d in ipairs(diag_order) do
    if d.severity == "error" and system.get_file_info(d.file) and open_at(d.file, d.line, d.col) then
      return
    end
  end
end

local function step_diagnostic(dir)
  local all = {}
  for _, d in ipairs(diag_order) do table.insert(all, d) end
  if #all == 0 then core.log("pascalkit: no diagnostics"); return end
  table.sort(all, function(a, b)
    if a.file ~= b.file then return a.file < b.file end
    return a.line < b.line
  end)
  local doc = core.active_view and core.active_view.doc
  local file = doc and doc.abs_filename or ""
  local line = doc and doc.abs_filename and (doc:get_selection()) or 0
  local function after(d) return d.file > file or (d.file == file and d.line > line) end
  local function before(d) return d.file < file or (d.file == file and d.line < line) end
  local pick
  if dir > 0 then
    for _, d in ipairs(all) do if after(d) then pick = d; break end end
    pick = pick or all[1]
  else
    for i = #all, 1, -1 do if before(all[i]) then pick = all[i]; break end end
    pick = pick or all[#all]
  end
  if open_at(pick.file, pick.line, pick.col) then
    core.status_view:show_message("!", severity_color(pick.severity),
      string.format("%s:%d: %s", common.basename(pick.file), pick.line,
                    diagnostic_text(line_diagnostics(pick.file, pick.line) or { pick })))
  end
end

-- Lines inserted or removed above a mark move it. A mark whose line is
-- deleted goes away. The next build replaces every mark.
local raw_insert = Doc.raw_insert
function Doc:raw_insert(line, col, text, ...)
  local list = self.abs_filename and diags[self.abs_filename]
  if list then
    local _, n = text:gsub("\n", "")
    if n > 0 then
      local lead = #((self.lines[line] or ""):match("^[ \t]*"))
      for _, d in ipairs(list) do
        if d.line > line or (d.line == line and col <= lead + 1) then d.line = d.line + n end
      end
    end
  end
  return raw_insert(self, line, col, text, ...)
end

local raw_remove = Doc.raw_remove
function Doc:raw_remove(line1, col1, line2, col2, ...)
  local list = self.abs_filename and diags[self.abs_filename]
  if list and line2 > line1 then
    local head_kept = (self.lines[line1] or ""):sub(1, col1 - 1):match("%S") ~= nil
    local tail_kept = (self.lines[line2] or ""):sub(col2):match("%S") ~= nil
    local keep = {}
    for _, d in ipairs(list) do
      if d.line > line2 then
        d.line = d.line - (line2 - line1); table.insert(keep, d)
      elseif d.line == line2 then
        if tail_kept then d.line = line1; table.insert(keep, d) end
      elseif d.line == line1 then
        if head_kept then table.insert(keep, d) end
      elseif d.line < line1 then
        table.insert(keep, d)
      end
    end
    if #keep ~= #list then
      local gone = {}
      for _, d in ipairs(list) do gone[d] = true end
      for _, d in ipairs(keep) do gone[d] = nil end
      for i = #diag_order, 1, -1 do if gone[diag_order[i]] then table.remove(diag_order, i) end end
      diags[self.abs_filename] = keep
    end
  end
  return raw_remove(self, line1, col1, line2, col2, ...)
end

local function squiggle(x1, x2, y, color)
  local w = math.max(2, math.floor(2 * SCALE))
  local h = math.max(1, math.floor(SCALE + 0.5))
  local i = 0
  while x1 < x2 do
    renderer.draw_rect(x1, y + (i % 2) * h, math.min(w, x2 - x1), h, color)
    x1, i = x1 + w, i + 1
  end
end

local draw_line_text = DocView.draw_line_text
function DocView:draw_line_text(line, x, y)
  local lh = draw_line_text(self, line, x, y)
  local list = line_diagnostics(self.doc.abs_filename, line)
  if list then
    local text = self.doc.lines[line] or ""
    local first = text:find("%S") or 1
    local last = #text:gsub("%s+$", "") + 1
    local x1 = x + self:get_col_x_offset(line, first)
    local x2 = x + self:get_col_x_offset(line, math.max(last, first))
    x2 = math.max(x2, x1 + self:get_font():get_width("    "))
    x2 = math.min(x2, self.position.x + self.size.x)
    local font_h = self:get_font():get_height()
    local uy = y + self:get_line_text_y_offset() + font_h - math.max(1, math.floor(SCALE))
    squiggle(x1, x2, uy, severity_color(list[1].severity))
  end
  return lh
end

if not core.status_view:get_item("pascalkit:diagnostic") then core.status_view:add_item({
  name = "pascalkit:diagnostic",
  alignment = StatusView.Item.LEFT,
  predicate = function()
    local dv = core.active_view
    if not (dv and dv:is(DocView) and dv.doc and dv.doc.abs_filename) then return false end
    return line_diagnostics(dv.doc.abs_filename, (dv.doc:get_selection())) ~= nil
  end,
  get_item = function()
    local dv = core.active_view
    local list = line_diagnostics(dv.doc.abs_filename, (dv.doc:get_selection()))
    if not list then return {} end
    return { severity_color(list[1].severity), diagnostic_text(list) }
  end,
  command = "pascalkit:next-diagnostic",
  tooltip = "F4: next diagnostic, Shift+F4: previous",
}) end

local hover_tip = false
local on_mouse_moved = DocView.on_mouse_moved
function DocView:on_mouse_moved(x, y, ...)
  local r = on_mouse_moved(self, x, y, ...)
  local list
  if self.hovering_gutter and self.doc.abs_filename and diags[self.doc.abs_filename] then
    local line = self:resolve_screen_position(x, y)
    list = line_diagnostics(self.doc.abs_filename, line)
  end
  if list then
    core.status_view:show_tooltip({ severity_color(list[1].severity), diagnostic_text(list) })
    hover_tip = true
  elseif hover_tip then
    core.status_view:remove_tooltip()
    hover_tip = false
  end
  return r
end

local on_mouse_left = DocView.on_mouse_left
function DocView:on_mouse_left(...)
  if hover_tip then core.status_view:remove_tooltip(); hover_tip = false end
  return on_mouse_left(self, ...)
end

-- =============================================================================
--  Building
-- =============================================================================
local busy_fg = false
local busy_bg = false
local saving_for_build = false

local function count_text()
  local e, w = count_diagnostics()
  local parts = {}
  if e > 0 then table.insert(parts, e .. (e == 1 and " error" or " errors")) end
  if w > 0 then table.insert(parts, w .. (w == 1 and " warning" or " warnings")) end
  return table.concat(parts, ", ")
end

local function failure_line(output)
  return output:match("[^\n]*%(%d+[^%)]*%) Error:[^\n]*")
      or output:match("[^\n]*%(%d+[^%)]*%) Fatal:[^\n]*")
      or output:match("[^\n]*Error:[^\n]*")
      or output:match("[^\n]*Fatal:[^\n]*")
end

-- Run pkgdb. Returns the combined output and the exit code (nil if it could
-- not be started). Call from a thread.
local function run_pkgdb(args, dir)
  local pkgdb = cfg().root .. "/tools/pkgdb"
  local cmd = { pkgdb }
  for _, a in ipairs(args) do table.insert(cmd, a) end
  local ok, proc = pcall(process.start, cmd, { cwd = dir, stderr = process.REDIRECT_STDOUT })
  if not ok then return string.format("cannot run %s (%s)", pkgdb, tostring(proc)), nil end
  local chunks = {}
  while true do
    local s = proc:read_stdout()
    if s and #s > 0 then
      table.insert(chunks, s)
    elseif not proc:running() then
      local rest = proc:read_stdout()
      if rest and #rest > 0 then table.insert(chunks, rest) else break end
    else
      coroutine.yield(0.05)
    end
  end
  local output = table.concat(chunks)
  local f = io.open(log_path, "w")
  if f then f:write(output); f:close() end
  local base = marker(output, "pascalkit%-directory") or dir
  local list, assembled = parse_diagnostics(output, base)
  set_diagnostics(list, assembled)
  return output, proc:returncode(), marker(output, "pascalkit%-built"), base
end

-- Build the current file. on_ok(program, directory) runs after a good build.
local function build(on_ok)
  if busy_fg then core.warn("pascalkit: a build is already running"); return end
  local doc = current_file()
  if not doc then return end
  saving_for_build = true
  local ok, err = pcall(save_all_dirty)
  saving_for_build = false
  if not ok then core.error("pascalkit: %s", tostring(err)); return end

  local src = doc.abs_filename
  local dir = project_dir(src) or common.dirname(src)
  busy_fg = true
  core.log_quiet("pascalkit: building %s", common.basename(src))

  core.add_thread(function()
    while busy_bg do coroutine.yield(0.05) end
    local output, rc, bin, built_dir = run_pkgdb({ "--build", src }, dir)
    busy_fg = false
    if rc == nil then core.error("pascalkit: %s", output); return end
    if rc == 0 and bin then
      local counts = count_text()
      if counts ~= "" then
        core.log("pascalkit: built %s  (%s: F4 goes to them)", bin, counts)
      else
        core.log("pascalkit: built %s", bin)
      end
      if on_ok then on_ok(bin, built_dir or dir) end
    else
      local first = failure_line(output) or ("exit code " .. tostring(rc))
      core.error("%s", "pascalkit: build failed: " .. first .. "  (Ctrl+F7 for the full log)")
      jump_to_first_error()
    end
  end)
end

local bg_request
local bg_thread = false

local function save_build_target(file)
  if not pascal_source(file) then return nil end
  if file:match("%.inc$") and not project_dir(file) then return nil end
  return file, project_dir(file) or common.dirname(file)
end

local function request_background_build(target, dir)
  bg_request = { target = target, dir = dir, at = system.get_time() + (cfg().build_on_save_delay or 0.3) }
  if bg_thread then return end
  bg_thread = true
  core.add_thread(function()
    while bg_request do
      local r = bg_request
      if system.get_time() < r.at or busy_fg or busy_bg then
        coroutine.yield(0.05)
      else
        bg_request = nil
        busy_bg = true
        local output, rc = run_pkgdb({ "--build", r.target }, r.dir)
        busy_bg = false
        local name = common.basename(r.target)
        if rc == nil then
          core.error("pascalkit: %s", output)
        elseif rc == 0 then
          local counts = count_text()
          core.log_quiet("pascalkit: background build ok: %s", name)
          core.status_view:show_message("i", style.good,
            "pascalkit: built " .. name .. (counts ~= "" and ("  (" .. counts .. ": F4)") or ""))
        else
          local counts = count_text()
          core.log_quiet("pascalkit: background build failed: %s", name)
          core.status_view:show_message("!", style.error, "pascalkit: build of " .. name .. " failed"
            .. (counts ~= "" and ("  (" .. counts .. ": F4 goes to them)") or "  (Ctrl+F7 for the log)"))
        end
      end
    end
    bg_thread = false
  end)
end

local doc_save = Doc.save
function Doc:save(...)
  local res = doc_save(self, ...)
  if cfg().build_on_save and not saving_for_build and self.abs_filename then
    local target, dir = save_build_target(self.abs_filename)
    if target then request_background_build(target, dir) end
  end
  return res
end

-- =============================================================================
--  Breakpoints. F8 toggles. Shift+F9 starts gdb stopped at them.
-- =============================================================================
local breakpoints = {}

local function toggle_breakpoint()
  local doc = core.active_view and core.active_view.doc
  if not (doc and doc.abs_filename) then return end
  local line = doc:get_selection()
  local set = breakpoints[doc.abs_filename] or {}
  breakpoints[doc.abs_filename] = set
  set[line] = (not set[line]) or nil
  core.log_quiet("pascalkit: breakpoint %s at %s:%d", set[line] and "set" or "removed",
                 common.basename(doc.abs_filename), line)
end

local function gdb_breakpoint_args()
  local args = {}
  for file, set in pairs(breakpoints) do
    for line in pairs(set) do
      table.insert(args, "-b " .. shell_quote(file .. ":" .. line))
    end
  end
  return table.concat(args, " ")
end

local function copy_breakpoint_addresses(bin)
  local locs = {}
  for file, set in pairs(breakpoints) do
    for line in pairs(set) do table.insert(locs, file .. ":" .. line) end
  end
  if #locs == 0 then return end
  local cmd = { cfg().root .. "/tools/pkgdb", "--addr", bin }
  for _, loc in ipairs(locs) do table.insert(cmd, loc) end
  local ok, p = pcall(process.start, cmd)
  if not ok or not p then return end
  p:wait(8000)
  local out, res = p:read_stdout(65536) or "", {}
  for line in out:gmatch("[^\n]+") do
    local addr = line:match("^(0x%x+)")
    if addr then table.insert(res, { addr = addr, text = line }) end
  end
  for line in (p:read_stderr(65536) or ""):gmatch("[^\n]+") do core.warn("%s", line) end
  if #res == 0 then return end
  local list = {}
  for _, a in ipairs(res) do
    core.log("pascalkit: edb breakpoint %s", a.text)
    table.insert(list, a.addr)
  end
  system.set_clipboard(table.concat(list, "\n"))
  core.log("pascalkit: %d breakpoint address(es) copied: in edb press Ctrl+G, paste one, then F2", #list)
end

local breakpoint_color = { common.color "#e0524a" }
local draw_line_gutter = DocView.draw_line_gutter
function DocView:draw_line_gutter(line, x, y, width)
  local lh = draw_line_gutter(self, line, x, y, width)
  local set = self.doc and self.doc.abs_filename and breakpoints[self.doc.abs_filename]
  if set and set[line] then
    local size = math.floor(self:get_line_height() * 0.5)
    renderer.draw_rect(x + style.padding.x / 2, y + (self:get_line_height() - size) / 2,
                       size, size, breakpoint_color)
  end
  local list = line_diagnostics(self.doc and self.doc.abs_filename, line)
  if list then
    renderer.draw_rect(x, y, math.max(2, math.floor(3 * SCALE)), self:get_line_height(),
                       severity_color(list[1].severity))
  end
  return lh
end

-- -------------------------------------------------------------- commands ---
command.add(is_pascal_context, {
  ["pascalkit:build"] = function() build() end,

  ["pascalkit:run"] = function()
    build(function(bin, dir)
      in_terminal(shell_quote(bin) ..
        '; rc=$?; printf "\\n[exit code %d] press Enter to close " "$rc"; read _',
        dir)
    end)
  end,

  ["pascalkit:debug-edb"] = function()
    build(function(bin, dir)
      copy_breakpoint_addresses(bin)
      launch({ "edb", "--run", bin }, dir)
    end)
  end,

  ["pascalkit:copy-breakpoint-addresses"] = function()
    build(function(bin) copy_breakpoint_addresses(bin) end)
  end,

  ["pascalkit:debug-gdb"] = function()
    build(function(bin, dir)
      local bps = gdb_breakpoint_args()
      if bps ~= "" then bps = bps .. " " end
      in_terminal(shell_quote(cfg().root .. "/tools/pkgdb") .. " -t " .. bps
                  .. shell_quote(bin), dir)
    end)
  end,

  ["pascalkit:show-log"] = function()
    local opened, doc = pcall(core.open_doc, log_path)
    if opened then core.root_view:open_doc(doc)
    else core.error("pascalkit: no build log yet") end
  end,

  ["pascalkit:toggle-breakpoint"] = toggle_breakpoint,

  ["pascalkit:clear-breakpoints"] = function()
    breakpoints = {}
    core.log("pascalkit: all breakpoints removed")
  end,

  ["pascalkit:next-diagnostic"] = function() step_diagnostic(1) end,
  ["pascalkit:previous-diagnostic"] = function() step_diagnostic(-1) end,

  ["pascalkit:clear-diagnostics"] = function()
    clear_diagnostics()
    core.log("pascalkit: diagnostics cleared")
  end,

  ["pascalkit:toggle-build-on-save"] = function()
    cfg().build_on_save = not cfg().build_on_save
    core.log("pascalkit: build on save %s", cfg().build_on_save and "on" or "off")
  end,
})

keymap.add {
  ["f7"]       = "pascalkit:build",
  ["f5"]       = "pascalkit:run",
  ["f9"]       = "pascalkit:debug-edb",
  ["shift+f9"] = "pascalkit:debug-gdb",
  ["ctrl+f7"]  = "pascalkit:show-log",
  ["f8"]       = "pascalkit:toggle-breakpoint",
  ["f4"]       = "pascalkit:next-diagnostic",
  ["shift+f4"] = "pascalkit:previous-diagnostic",
}

-- nasmkit binds the same keys with a predicate that is always true, and
-- whichever plugin loads last is tried first. Put ours first after every
-- plugin has loaded. The predicate is false on an assembly file, so the key
-- falls through to nasmkit there.
core.add_thread(function()
  coroutine.yield(0)
  local function front(stroke, cmd)
    local list = keymap.map[stroke]
    if type(list) ~= "table" then return end
    for i, c in ipairs(list) do
      if c == cmd and i ~= 1 then
        table.remove(list, i)
        table.insert(list, 1, cmd)
        return
      end
    end
  end
  front("f7", "pascalkit:build")
  front("f5", "pascalkit:run")
  front("f9", "pascalkit:debug-edb")
  front("shift+f9", "pascalkit:debug-gdb")
  front("ctrl+f7", "pascalkit:show-log")
  front("f8", "pascalkit:toggle-breakpoint")
  front("f4", "pascalkit:next-diagnostic")
  front("shift+f4", "pascalkit:previous-diagnostic")
end)

return {
  diagnostics = function() return diag_order end,
  line_diagnostics = line_diagnostics,
  clear_diagnostics = clear_diagnostics,
}
