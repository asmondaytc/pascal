-- mod-version:3
-- Drives the pascalkit Lite XL plugin headless (tests/pkgdb.sh).
-- Results go to $PK_TEST_RESULT, one "name ok|FAIL detail" line each.
local core = require "core"
local command = require "core.command"
local keymap = require "core.keymap"
local config = require "core.config"
local common = require "core.common"

local WORK = os.getenv("PK_WORKDIR")
local OUT = os.getenv("PK_TEST_RESULT")

core.add_thread(function()
  coroutine.yield(0.5)
  local f = io.open(OUT, "w")
  local function check(name, cond, detail)
    f:write(name, cond and " ok" or " FAIL", " ", tostring(detail or ""), "\n")
    f:flush()
  end
  local function logged_count(text)
    local n = 0
    for _, it in ipairs(core.log_items) do
      if it.text:find(text, 1, true) then n = n + 1 end
    end
    return n
  end
  local function wait_for(pred, secs)
    local t = system.get_time()
    while system.get_time() - t < (secs or 20) do
      if pred() then return true end
      coroutine.yield(0.05)
    end
    return pred()
  end
  local ok, err = pcall(function()
    local pk = require "plugins.pascalkit"
    local f7 = keymap.map["f7"] or {}
    local nasm_at
    for i, c in ipairs(f7) do if c == "nasmkit:build" then nasm_at = i end end
    check("key-order", f7[1] == "pascalkit:build" and (not nasm_at or nasm_at > 1),
          table.concat(f7, ","))

    local function write_file(path, text)
      local h = io.open(path, "w")
      h:write(text)
      h:close()
    end

    write_file(WORK .. "/empty.asm", "section .text\n")
    local asm = core.open_doc(WORK .. "/empty.asm")
    core.root_view:open_doc(asm)
    coroutine.yield(0.1)
    check("yield-asm", not command.is_valid("pascalkit:build"))
    if command.map and command.map["nasmkit:build"] then
      check("nasm-takes-asm", command.is_valid("nasmkit:build"))
    end

    write_file(WORK .. "/bad.pas",
      "program bad;\n{$mode objfpc}{$H+}\nbegin\n  writeln(missing);\nend.\n")
    local doc = core.open_doc(WORK .. "/bad.pas")
    local dv = core.root_view:open_doc(doc)
    doc:set_selection(1, 1)
    coroutine.yield(0.1)
    check("predicate-pas", command.is_valid("pascalkit:build"))

    local failed0 = logged_count("pascalkit: build failed")
    command.perform("pascalkit:build")
    wait_for(function() return logged_count("pascalkit: build failed") > failed0 end, 30)
    coroutine.yield(0.2)
    local path = doc.abs_filename
    local function describe()
      local t = {}
      for _, d in ipairs(pk.diagnostics()) do
        table.insert(t, common.basename(d.file) .. ":" .. d.line .. ":" .. d.severity)
      end
      return table.concat(t, ",")
    end
    local line, col = doc:get_selection()
    local errd = pk.line_diagnostics(path, 4)
    check("diag-jump", line == 4 and errd and errd[1].col == col, line .. ":" .. tostring(col))
    check("diag-error", errd and #errd == 1 and errd[1].severity == "error"
          and errd[1].msg:find("Identifier not found", 1, true), describe())
    check("diag-no-summary", #pk.diagnostics() == 1, describe())

    local item = core.status_view:get_item("pascalkit:diagnostic")
    local st = item and item.predicate() and item.get_item() or {}
    check("diag-status", tostring(st[2]):find("^error: Identifier not found") ~= nil, tostring(st[2]))
    local dok, derr = pcall(function()
      dv:draw_line_text(4, dv.position.x, dv.position.y)
      dv:draw_line_gutter(4, dv.position.x, dv.position.y, 40)
    end)
    check("diag-draw", dok, derr)

    doc:set_selection(1, 1)
    command.perform("pascalkit:next-diagnostic")
    local nline = doc:get_selection()
    command.perform("pascalkit:next-diagnostic")
    local wrap = doc:get_selection()
    check("diag-next", nline == 4 and wrap == 4, nline .. "," .. wrap)

    doc:insert(1, 1, "{ one }\n{ two }\n")
    local moved = pk.line_diagnostics(path, 6) and not pk.line_diagnostics(path, 4)
    doc:remove(1, 1, 3, 1)
    local back = pk.line_diagnostics(path, 4) ~= nil
    check("diag-follow", moved and back, describe())

    command.perform("pascalkit:clear-diagnostics")
    check("diag-clear", #pk.diagnostics() == 0, describe())

    doc:set_selection(4, 1)
    command.perform("pascalkit:toggle-breakpoint")
    check("breakpoint", logged_count("breakpoint set at bad.pas:4") > 0)

    write_file(WORK .. "/hello.pas", "program hello;\nbegin\n  writeln('hi');\nend.\n")
    local hello = core.open_doc(WORK .. "/hello.pas")
    core.root_view:open_doc(hello)
    hello:set_selection(3, 1)
    command.perform("pascalkit:toggle-breakpoint")
    local addr0 = logged_count("pascalkit: edb breakpoint ")
    command.perform("pascalkit:copy-breakpoint-addresses")
    wait_for(function() return logged_count("pascalkit: edb breakpoint ") > addr0 end, 30)
    local clip = system.get_clipboard() or ""
    check("edb-address", clip:match("^0x%x+") ~= nil, clip)

    config.plugins.pascalkit.build_on_save = true
    hello:set_selection(1, 1)
    hello:insert(3, 1, "  writeln(nope);\n")
    local bfail0 = logged_count("pascalkit: background build failed")
    hello:save()
    wait_for(function() return logged_count("pascalkit: background build failed") > bfail0 end, 30)
    local stayed = (hello:get_selection()) == 1
    check("save-build-fails", stayed and pk.line_diagnostics(hello.abs_filename, 3) ~= nil, describe())
    config.plugins.pascalkit.build_on_save = false
  end)
  if not ok then f:write("error FAIL ", tostring(err), "\n") end
  f:close()
  os.exit(0)
end)
