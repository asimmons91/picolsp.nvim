local t = require("tests.harness")
local completion = require("picolsp.completion")

local function with_clean_completion(fn)
  local old_completion = vim.lsp.completion
  completion.reset()
  local ok, err = pcall(fn)
  completion.reset()
  vim.lsp.completion = old_completion
  if not ok then
    error(err)
  end
end

local function make_active_buffer(client_id)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(0, buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "x = p8-up" })
  vim.lsp.completion = {
    enable = function()
      return true
    end,
    get = function() end,
  }
  local ok = completion.attach({ id = client_id or 9101 }, buf, { native_completion = true }, "0.6.0")
  t.eq(ok, true, "attach should succeed")
  return buf
end

t.test("P8SCII trigger_prefix matches client trigger grammar", function()
  local positives = {
    { "p8-", "" },
    { "p8-u", "" },
    { "p8-up", "" },
    { "p8-x-key", "" },
    { "p8-star-5p", "" },
    { "p8-upx", "" },
    { "x = p8-u", "" },
    { "btn(p8-up", "" },
    { "(p8-u", "" },
    { "+p8-u", "" },
    { "s = \"p8-u", "\"" },
    { "s = 'p8-up", "'" },
    { "-- p8-u", "" },
    { "--[[p8-up", "" },
    { "é p8-u", "" },
  }
  for _, tc in ipairs(positives) do
    local line, next_char = tc[1], tc[2]
    local prefix = completion.trigger_prefix(line, next_char)
    local want = line:match("(p8%-[a-z0-9%-]*)$")
    t.eq(prefix, want, "positive case: " .. line)
  end

  local negatives = {
    { "", "" },
    { "p8", "" },
    { "p8foo", "" },
    { "P8-up", "" },
    { "xp8-up", "" },
    { "_p8-up", "" },
    { "♥p8-up", "" },
    { "a-p8-up", "" },
    { "a-b", "" },
    { ".p8-u", "" },
    { ":p8-u", "" },
    { "p8-up", "x" },
    { "p8-", "u" },
    { "not-an-alias", "" },
  }
  for _, tc in ipairs(negatives) do
    t.eq(completion.trigger_prefix(tc[1], tc[2]), nil, "negative case: " .. tc[1] .. " / " .. tc[2])
  end
end)

t.test("P8SCII targeted trigger guards and dedupes", function()
  with_clean_completion(function()
    local buf = make_active_buffer()
    local calls = 0
    local function deps(overrides)
      local out = {
        mode = "i",
        pumvisible = false,
        snippet_active = false,
        modifiable = true,
        line = "btn(p8-u",
        col = 8,
        completion_get = function()
          calls = calls + 1
        end,
      }
      for k, v in pairs(overrides or {}) do
        out[k] = v
      end
      return out
    end
    t.eq(completion._maybe_trigger(buf, deps()), true, "positive trigger")
    t.eq(calls, 1, "one completion request")
    t.eq(completion._maybe_trigger(buf, deps()), false, "same token state deduped")
    t.eq(calls, 1, "still one completion request after dedupe")

    -- Text change creates a new changedtick and token state.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "btn(p8-up" })
    t.eq(completion._maybe_trigger(buf, deps({ line = "btn(p8-up", col = 9 })), true, "new token state")
    t.eq(calls, 2, "second token state requested completion")

    for _, tc in ipairs({
      { "menu visible", { pumvisible = true } },
      { "snippet active", { snippet_active = true } },
      { "normal mode", { mode = "n" } },
      { "not modifiable", { modifiable = false } },
      { "non-trigger", { line = "x = a-b", col = 7 } },
      { "mid token", { line = "btn(p8-up", col = 8 } },
      { "member context", { line = "t.p8-u", col = 6 } },
    }) do
      local before = calls
      t.eq(completion._maybe_trigger(buf, deps(tc[2])), false, tc[1])
      t.eq(calls, before, tc[1] .. " must not request completion")
    end

    -- Re-entrant completion_get must not recurse.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "btn(p8-u" })
    local reentrant_calls = 0
    local function reentrant_get()
      reentrant_calls = reentrant_calls + 1
      t.eq(completion._maybe_trigger(buf, deps({ line = "btn(p8-u", col = 8 })), false, "reentrant")
    end
    t.eq(completion._maybe_trigger(buf, deps({ completion_get = reentrant_get })), true, "outer trigger")
    t.eq(reentrant_calls, 1, "reentrant completion_get called once")
    t.eq(completion._maybe_trigger(buf, deps({ line = "btn(p8-u", col = 8 })), false, "after reentry")

    -- A failing completion_get is non-fatal and does not poison dedupe.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "btn(p8-u" })
    t.eq(
      completion._maybe_trigger(buf, deps({
        completion_get = function()
          error("boom")
        end,
      })),
      false,
      "failing completion_get"
    )
    t.eq(completion._maybe_trigger(buf, deps()), true, "retry after completion_get failure")
  end)
end)

t.test("P8SCII glyph convert shim marks insertion format", function()
  local glyph = {
    filterText = "p8-up",
    textEdit = { newText = "\u{2b06}\u{fe0f}" },
    insertTextFormat = 1,
  }
  t.eq(next(completion._convert_item(glyph)), nil, "convert returns no extra complete-item fields")
  t.eq(glyph.insertTextFormat, 2, "glyph item marked snippet for CompleteDone expansion")
  local normal = { filterText = "print", textEdit = { newText = "print" }, insertTextFormat = 1 }
  completion._convert_item(normal)
  t.eq(normal.insertTextFormat, 1, "normal item format unchanged")
  local plain = { filterText = "p8-up", insertTextFormat = 1 }
  completion._convert_item(plain)
  t.eq(plain.insertTextFormat, 1, "item without textEdit unchanged")
  completion._convert_item(nil)
end)

t.test("P8SCII trigger is inactive for unattached buffers", function()
  completion.reset()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(0, buf)
  local calls = 0
  t.eq(
    completion._maybe_trigger(buf, {
      mode = "i",
      pumvisible = false,
      snippet_active = false,
      modifiable = true,
      line = "p8-u",
      col = 4,
      completion_get = function()
        calls = calls + 1
      end,
    }),
    false,
    "unattached buffer"
  )
  t.eq(calls, 0, "no completion request")
end)
