-- PICO-8-aware Enter and indentation planning for the Neovim plugin.
local M = {}

local KEYWORDS = {
  ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
  ["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
  ["function"] = true, ["goto"] = true, ["if"] = true, ["in"] = true,
  ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
  ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
  ["until"] = true, ["while"] = true,
}

local SECTION_NAMES = {
  "__lua__", "__gfx__", "__gff__", "__label__", "__map__", "__sfx__",
  "__music__", "__change_mask__",
}

local MAX_TAB_SIZE = 16
local DEFAULT_TAB_SIZE = 2

local function normalize_options(opts)
  opts = opts or {}
  local tab_size = tonumber(opts.tab_size) or DEFAULT_TAB_SIZE
  if tab_size <= 0 then
    tab_size = DEFAULT_TAB_SIZE
  end
  if tab_size > MAX_TAB_SIZE then
    tab_size = MAX_TAB_SIZE
  end
  return {
    tab_size = tab_size,
    insert_spaces = opts.insert_spaces ~= false,
  }
end

local function indent_unit(opts)
  if opts.insert_spaces then
    return string.rep(" ", opts.tab_size)
  end
  return "\t"
end

local function is_section_delimiter(line)
  for _, name in ipairs(SECTION_NAMES) do
    if line:sub(1, #name) == name then
      return name
    end
  end
  if line:sub(1, 7) == "__meta:" then
    local rest = line:sub(8)
    local idx = rest:find("__", 1, true)
    if idx then
      return line:sub(1, 7 + idx + 1)
    end
  end
  return nil
end

local function is_ident_start(b)
  return b and ((b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b >= 128)
end

local function is_ident_char(b)
  return is_ident_start(b) or (b and b >= 48 and b <= 57)
end

local function is_digit(b)
  return b and b >= 48 and b <= 57
end

local function long_open(line, pos)
  if line:byte(pos) ~= 91 then
    return nil
  end
  local j = pos + 1
  local eq = 0
  while line:byte(j) == 61 do
    eq = eq + 1
    j = j + 1
  end
  if line:byte(j) ~= 91 then
    return nil
  end
  return eq, j
end

local function analyze(lines, is_cart)
  local result = {
    code = {},
    directive = {},
    multi = {},
    tokens = {},
  }
  local in_lua = not is_cart
  local long_state = nil

  for li = 1, #lines do
    local line = lines[li]
    if li == 1 and line:sub(1, 3) == "\239\187\191" then
      line = line:sub(4)
    end
    if is_cart then
      local section = is_section_delimiter(line)
      if section then
        result.code[li] = false
        in_lua = section == "__lua__"
      else
        result.code[li] = in_lua
      end
    else
      result.code[li] = true
    end

    local toks = {}
    result.tokens[li] = toks
    if result.code[li] then
      local start_pos = 1
      if long_state then
        result.multi[li] = true
        local close = long_state
        local idx = line:find(close, 1, true)
        if not idx then
          start_pos = #line + 1
        else
          long_state = nil
          start_pos = idx + #close
        end
      elseif line:match("^[ \t]*#include") then
        result.directive[li] = true
        start_pos = #line + 1
      end

      local i = start_pos
      while i <= #line do
        local b = line:byte(i)
        if b == 32 or b == 9 or b == 11 or b == 12 then
          i = i + 1
        elseif b == 45 and line:byte(i + 1) == 45 then
          local level = long_open(line, i + 2)
          if level then
            local close = "]" .. string.rep("=", level) .. "]"
            local _, open_last = long_open(line, i + 2)
            local e = line:find(close, open_last + 1, true)
            if e then
              i = e + #close
            else
              long_state = close
              result.multi[li] = true
              break
            end
          else
            break
          end
        elseif b == 47 and line:byte(i + 1) == 47 then
          break
        elseif b == 34 or b == 39 then
          local quote = b
          local start = i
          i = i + 1
          while i <= #line do
            local c = line:byte(i)
            if c == 92 then
              i = i + 2
            elseif c == quote then
              i = i + 1
              break
            else
              i = i + 1
            end
          end
          if i > #line + 1 then
            i = #line + 1
          end
          toks[#toks + 1] = { kind = "string", text = line:sub(start, math.min(i - 1, #line)) }
        elseif b == 91 then
          local level = long_open(line, i)
          if level then
            local close = "]" .. string.rep("=", level) .. "]"
            local _, open_last = long_open(line, i)
            local e = line:find(close, open_last + 1, true)
            if e then
              toks[#toks + 1] = { kind = "string", text = line:sub(i, e + #close - 1) }
              i = e + #close
            else
              long_state = close
              result.multi[li] = true
              break
            end
          else
            toks[#toks + 1] = { kind = "symbol", text = "[" }
            i = i + 1
          end
        elseif is_ident_start(b) then
          local start = i
          i = i + 1
          while i <= #line and is_ident_char(line:byte(i)) do
            i = i + 1
          end
          local text = line:sub(start, i - 1)
          toks[#toks + 1] = {
            kind = KEYWORDS[text] and "keyword" or "ident",
            text = text,
          }
        elseif is_digit(b) or (b == 46 and is_digit(line:byte(i + 1))) then
          local start = i
          i = i + 1
          while i <= #line do
            local c = line:byte(i)
            if is_ident_char(c) or c == 46 then
              i = i + 1
            else
              break
            end
          end
          toks[#toks + 1] = { kind = "number", text = line:sub(start, i - 1) }
        else
          toks[#toks + 1] = { kind = "symbol", text = string.char(b) }
          i = i + 1
        end
      end
    end
  end
  return result
end

local function is_kw(tok, text)
  return tok ~= nil and tok.kind == "keyword" and tok.text == text
end

local function is_end_token(tok)
  return is_kw(tok, "end")
end

local function find_kw_after(tokens, start_idx, text)
  for i = start_idx + 1, #tokens do
    if is_kw(tokens[i], text) then
      return i
    end
  end
  return nil
end

local function matching_paren(tokens, open_idx)
  if not tokens[open_idx] or tokens[open_idx].text ~= "(" then
    return nil
  end
  local depth = 0
  for i = open_idx, #tokens do
    local text = tokens[i].text
    if text == "(" then
      depth = depth + 1
    elseif text == ")" then
      depth = depth - 1
      if depth == 0 then
        return i
      end
    end
  end
  return nil
end

local function has_code_after(tokens, idx)
  for i = idx + 1, #tokens do
    if tokens[i].text ~= ";" then
      return true
    end
  end
  return false
end

local function first_function_params_close(tokens)
  for i = 1, #tokens do
    if is_kw(tokens[i], "function") then
      local open_idx = nil
      for j = i + 1, #tokens do
        if tokens[j].text == "(" then
          open_idx = j
          break
        end
      end
      if not open_idx then
        return nil
      end
      return matching_paren(tokens, open_idx)
    end
  end
  return nil
end

local function classify_tokens(tokens, base, opts)
  local body = base .. indent_unit(opts)
  local n = #tokens
  local function result(action, closer)
    return { action = action, closer = closer or "", base = base, body = body }
  end
  if n == 0 then
    return result("pass")
  end
  local first = tokens[1]
  local last = tokens[n]

  if is_kw(first, "if") or is_kw(first, "while") then
    local sep = nil
    local shorthand = false
    if tokens[2] and tokens[2].text == "(" then
      local close = matching_paren(tokens, 2)
      local next_tok = close and tokens[close + 1] or nil
      local is_separator = next_tok and next_tok.kind == "keyword"
        and (next_tok.text == "do" or (is_kw(first, "if") and next_tok.text == "then"))
      if is_separator then
        sep = close + 1
      else
        shorthand = true
      end
    else
      sep = find_kw_after(tokens, 1, "then") or find_kw_after(tokens, 1, "do")
      if is_kw(first, "while") and sep and not is_kw(tokens[sep], "do") then
        sep = find_kw_after(tokens, 1, "do")
      end
    end
    if shorthand or not sep then
      return result("same")
    end
    if is_end_token(last) then
      return result("pass")
    end
    if has_code_after(tokens, sep) then
      return result("body")
    end
    return result("block", "end")
  end

  if is_kw(first, "for") then
    if is_end_token(last) then
      return result("pass")
    end
    local sep = find_kw_after(tokens, 1, "do")
    if not sep then
      return result("same")
    end
    if has_code_after(tokens, sep) then
      return result("body")
    end
    return result("block", "end")
  end

  if is_kw(first, "do") then
    if is_end_token(last) then
      return result("pass")
    end
    if has_code_after(tokens, 1) then
      return result("body")
    end
    return result("block", "end")
  end

  if is_kw(first, "repeat") then
    local until_idx = find_kw_after(tokens, 1, "until")
    if until_idx then
      return result("pass")
    end
    if has_code_after(tokens, 1) then
      return result("body")
    end
    return result("block", "until")
  end

  if is_kw(first, "elseif") then
    if is_end_token(last) then
      return result("pass")
    end
    local sep = find_kw_after(tokens, 1, "then") or find_kw_after(tokens, 1, "do")
    if not sep then
      return result("same")
    end
    return result("body")
  end

  if is_kw(first, "else") then
    if is_end_token(last) then
      return result("pass")
    end
    return result("body")
  end

  if is_kw(first, "end") or is_kw(first, "until") then
    return result("pass")
  end

  for _, tok in ipairs(tokens) do
    if is_kw(tok, "function") then
      if is_end_token(last) then
        return result("pass")
      end
      local close = first_function_params_close(tokens)
      if not close then
        return result("pass")
      end
      if has_code_after(tokens, close) then
        return result("body")
      end
      return result("block", "end")
    end
  end

  return result("pass")
end

local function base_indent(line)
  local stripped = line
  if stripped:sub(1, 3) == "\239\187\191" then
    stripped = stripped:sub(4)
  end
  return stripped:match("^[ \t]*") or ""
end

local function classify_line(lines, is_cart, line_index, opts, analyzed)
  if type(line_index) ~= "number" or line_index < 0 or line_index >= #lines then
    return nil
  end
  analyzed = analyzed or analyze(lines, is_cart)
  local li = line_index + 1
  if not analyzed.code[li] or analyzed.directive[li] or analyzed.multi[li] then
    return nil
  end
  local base = base_indent(lines[li])
  local cls = classify_tokens(analyzed.tokens[li], base, opts)
  cls.line_index = line_index
  return cls
end

--- Classify a line for PICO-8 Enter/indent behavior. Returns nil when the
--- line is non-code/ineligible; otherwise { action, closer, base, body }.
function M.classify_line(lines, is_cart, line_index, opts)
  return classify_line(lines, is_cart, line_index, normalize_options(opts))
end

--- Return the indentation string for a new line after line_index, or nil
--- when the line is ineligible and the caller should keep normal behavior.
function M.indent(lines, is_cart, line_index, opts)
  local cls = classify_line(lines, is_cart, line_index, normalize_options(opts))
  if not cls then
    return nil
  end
  if cls.action == "block" or cls.action == "body" then
    return cls.body
  end
  return cls.base
end

--- Plan a smart-Enter edit at the cursor. `lines` are 0-based buffer lines
--- (Lua table is 1-based), line_index/column are 0-based. Returns nil for pass.
function M.plan(lines, is_cart, line_index, column, opts)
  opts = normalize_options(opts)
  if type(line_index) ~= "number" or line_index < 0 or line_index >= #lines then
    return nil
  end
  local line = lines[line_index + 1] or ""
  if type(column) ~= "number" or column < 0 or column > #line then
    return nil
  end
  if not line:sub(column + 1):match("^[ \t]*$") then
    return nil
  end
  local cls = classify_line(lines, is_cart, line_index, opts)
  if not cls or cls.action == "pass" then
    return nil
  end
  local replacement
  local indent
  if cls.action == "block" then
    replacement = { "", cls.body, cls.base .. cls.closer }
    indent = cls.body
  elseif cls.action == "body" then
    replacement = { "", cls.body }
    indent = cls.body
  else
    replacement = { "", cls.base }
    indent = cls.base
  end
  return {
    action = cls.action,
    replacement_lines = replacement,
    end_column = #line,
    cursor_line = line_index + 1,
    cursor_column = #indent,
  }
end

--- Convert a UTF-8 byte index in s to UTF-16 code units (LSP default).
local function utf16_units(s)
  local units = 0
  local i = 1
  while i <= #s do
    local b = s:byte(i)
    if b < 0x80 then
      units = units + 1
      i = i + 1
    elseif b < 0xE0 then
      units = units + 1
      i = i + 2
    elseif b < 0xF0 then
      units = units + 1
      i = i + 3
    else
      units = units + 2
      i = i + 4
    end
  end
  return units
end

local function byte_col_to_lsp_char(line, byte_col, encoding)
  local prefix = line:sub(1, byte_col)
  if encoding == "utf-8" then
    return byte_col
  end
  return utf16_units(prefix)
end

local function lsp_char_to_byte_col(line, char, encoding)
  if encoding == "utf-8" then
    if char < 0 or char > #line then
      return nil
    end
    return char
  end
  local units = 0
  local i = 1
  while i <= #line do
    if units == char then
      return i - 1
    end
    local b = line:byte(i)
    local add = 1
    if b < 0x80 then
      i = i + 1
    elseif b < 0xE0 then
      i = i + 2
    elseif b < 0xF0 then
      i = i + 3
    else
      add = 2
      i = i + 4
    end
    if units + add > char then
      return nil
    end
    units = units + add
  end
  if units == char then
    return #line
  end
  return nil
end

local function split_replacement_lines(text)
  local out = {}
  local start = 1
  local i = 1
  while i <= #text do
    local b = text:byte(i)
    if b == 13 then
      out[#out + 1] = text:sub(start, i - 1)
      if text:byte(i + 1) == 10 then
        i = i + 2
      else
        i = i + 1
      end
      start = i
    elseif b == 10 then
      out[#out + 1] = text:sub(start, i - 1)
      i = i + 1
      start = i
    else
      i = i + 1
    end
  end
  out[#out + 1] = text:sub(start)
  return out
end

local function valid_position(pos)
  return type(pos) == "table"
    and type(pos.line) == "number" and pos.line >= 0 and pos.line % 1 == 0
    and type(pos.character) == "number" and pos.character >= 0 and pos.character % 1 == 0
end

--- Validate a picolsp/enter response against current buffer lines. Returns
--- "apply", edits, cursor, or nil, "pass", or nil, reason.
function M.validate_response(response, lines, encoding)
  if type(response) ~= "table" then
    return nil, nil, "malformed response"
  end
  if response.protocolVersion ~= 1 then
    return nil, nil, "unsupported protocol version"
  end
  if response.status == "pass" then
    return "pass", nil, nil
  end
  if response.status ~= "apply" then
    return nil, nil, "unknown status"
  end
  if type(response.edits) ~= "table" or #response.edits == 0 then
    return nil, nil, "missing edits"
  end
  if not valid_position(response.cursor) then
    return nil, nil, "missing cursor"
  end
  local converted = {}
  local last_line, last_col = -1, -1
  for i, edit in ipairs(response.edits) do
    if type(edit) ~= "table" or type(edit.newText) ~= "string" or type(edit.range) ~= "table"
      or not valid_position(edit.range.start) or not valid_position(edit.range["end"]) then
      return nil, nil, "malformed edit"
    end
    local s, e = edit.range.start, edit.range["end"]
    if s.line >= #lines or e.line >= #lines then
      return nil, nil, "edit line out of range"
    end
    if s.line > e.line or (s.line == e.line and s.character > e.character) then
      return nil, nil, "reversed edit range"
    end
    if s.line < last_line or (s.line == last_line and s.character < last_col) then
      return nil, nil, "overlapping or unsorted edits"
    end
    local s_col = lsp_char_to_byte_col(lines[s.line + 1], s.character, encoding)
    local e_col = lsp_char_to_byte_col(lines[e.line + 1], e.character, encoding)
    if not s_col or not e_col then
      return nil, nil, "edit character out of range"
    end
    converted[#converted + 1] = {
      start_line = s.line,
      start_col = s_col,
      end_line = e.line,
      end_col = e_col,
      lines = split_replacement_lines(edit.newText),
    }
    last_line, last_col = e.line, e.character
  end
  local simulated = {}
  for i, line in ipairs(lines) do
    simulated[i] = line
  end
  for i = #converted, 1, -1 do
    local e = converted[i]
    local prefix = simulated[e.start_line + 1]:sub(1, e.start_col)
    local suffix = simulated[e.end_line + 1]:sub(e.end_col + 1)
    local repl = {}
    repl[1] = prefix .. e.lines[1]
    for k = 2, #e.lines do
      repl[k] = e.lines[k]
    end
    repl[#repl] = repl[#repl] .. suffix
    local remove_count = e.end_line - e.start_line + 1
    for _ = 1, remove_count do
      table.remove(simulated, e.start_line + 1)
    end
    for k = #repl, 1, -1 do
      table.insert(simulated, e.start_line + 1, repl[k])
    end
  end
  if response.cursor.line >= #simulated then
    return nil, nil, "cursor line out of range"
  end
  local cursor_col = lsp_char_to_byte_col(simulated[response.cursor.line + 1], response.cursor.character, encoding)
  if not cursor_col then
    return nil, nil, "cursor character out of range"
  end
  return "apply", converted, { line = response.cursor.line, col = cursor_col }
end

local function buffer_options(bufnr)
  local shiftwidth = vim.bo[bufnr].shiftwidth
  if not shiftwidth or shiftwidth <= 0 then
    shiftwidth = vim.bo[bufnr].tabstop
  end
  return normalize_options({
    tab_size = shiftwidth,
    insert_spaces = vim.bo[bufnr].expandtab,
  })
end

local function buffer_is_cart(bufnr)
  return vim.bo[bufnr].filetype == "pico8"
end

local function indentexpr_for(bufnr, lnum)
  if lnum <= 1 then
    return 0
  end
  local prev = vim.fn.prevnonblank(lnum - 1)
  if prev <= 0 then
    return 0
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, true)
  if prev > #lines then
    return -1
  end
  local opts = buffer_options(bufnr)
  local cls = classify_line(lines, buffer_is_cart(bufnr), prev - 1, opts)
  if not cls then
    return -1
  end
  local shiftwidth = opts.tab_size
  local indent = vim.fn.indent(prev)
  if cls.action == "block" or cls.action == "body" then
    indent = indent + shiftwidth
  end
  local current = lines[lnum] or ""
  local first = current:match("^%s*([%a_][%w_]*)")
  if first == "end" or first == "until" or first == "else" or first == "elseif" then
    indent = indent - shiftwidth
  elseif current:match("^%s*[%)%]%}]") then
    indent = indent - shiftwidth
  end
  if indent < 0 then
    indent = 0
  end
  return indent
end

--- Neovim indentexpr implementation for pico8/pico8-lua buffers.
function M.indentexpr()
  return indentexpr_for(vim.api.nvim_get_current_buf(), vim.v.lnum)
end

function M._indentexpr_for(bufnr, lnum)
  return indentexpr_for(bufnr, lnum)
end

function M._indent_for_buffer(bufnr, line_index, opts)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, true)
  return M.indent(lines, buffer_is_cart(bufnr), line_index, opts or buffer_options(bufnr))
end

function M._options_for_buffer(bufnr)
  return buffer_options(bufnr)
end

function M._is_cart(bufnr)
  return buffer_is_cart(bufnr)
end

_G._picolsp_indentexpr = M.indentexpr

function M._byte_col_to_lsp_char(line, byte_col, encoding)
  return byte_col_to_lsp_char(line, byte_col, encoding)
end

function M._utf16_units(s)
  return utf16_units(s)
end

function M._split_replacement_lines(text)
  return split_replacement_lines(text)
end

return M
