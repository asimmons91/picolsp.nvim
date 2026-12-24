-- Pure-Lua SHA-256 fallback for Neovim 0.11, where vim.fn.sha256() rejects
-- binary strings containing NUL bytes.
local bit = _G.bit or require("bit")
local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot
local rshift, lshift, ror, tohex = bit.rshift, bit.lshift, bit.ror, bit.tohex

local M = {}

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
  0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
  0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function u32(value)
  return band(value, 0xffffffff)
end

local function pad_message(data)
  local len = #data
  local bit_len = len * 8
  local high = math.floor(bit_len / 4294967296)
  local low = bit_len % 4294967296
  local pad_len = (56 - ((len + 1) % 64)) % 64
  local high_bytes = string.char(
    math.floor(high / 16777216) % 256,
    math.floor(high / 65536) % 256,
    math.floor(high / 256) % 256,
    high % 256
  )
  local low_bytes = string.char(
    math.floor(low / 16777216) % 256,
    math.floor(low / 65536) % 256,
    math.floor(low / 256) % 256,
    low % 256
  )
  return data .. "\128" .. string.rep("\0", pad_len) .. high_bytes .. low_bytes
end

--- Return the lowercase hex SHA-256 digest of `data`.
function M.hex(data)
  local msg = pad_message(data)
  local h0, h1, h2, h3 = 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
  local h4, h5, h6, h7 = 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
  local w = {}

  for offset = 1, #msg, 64 do
    for i = 0, 15 do
      local j = offset + i * 4
      local b1, b2, b3, b4 = string.byte(msg, j, j + 3)
      w[i] = bor(lshift(b1, 24), lshift(b2, 16), lshift(b3, 8), b4)
    end
    for i = 16, 63 do
      local x = w[i - 15]
      local y = w[i - 2]
      local s0 = bxor(ror(x, 7), ror(x, 18), rshift(x, 3))
      local s1 = bxor(ror(y, 17), ror(y, 19), rshift(y, 10))
      w[i] = u32(w[i - 16] + s0 + w[i - 7] + s1)
    end

    local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
    for i = 0, 63 do
      local s1 = bxor(ror(e, 6), ror(e, 11), ror(e, 25))
      local ch = bxor(g, band(e, bxor(f, g)))
      local temp1 = u32(h + s1 + ch + K[i + 1] + w[i])
      local s0 = bxor(ror(a, 2), ror(a, 13), ror(a, 22))
      local maj = bxor(band(a, b), band(a, c), band(b, c))
      local temp2 = u32(s0 + maj)
      h = g
      g = f
      f = e
      e = u32(d + temp1)
      d = c
      c = b
      b = a
      a = u32(temp1 + temp2)
    end

    h0 = u32(h0 + a)
    h1 = u32(h1 + b)
    h2 = u32(h2 + c)
    h3 = u32(h3 + d)
    h4 = u32(h4 + e)
    h5 = u32(h5 + f)
    h6 = u32(h6 + g)
    h7 = u32(h7 + h)
  end

  return tohex(h0, 8)
    .. tohex(h1, 8)
    .. tohex(h2, 8)
    .. tohex(h3, 8)
    .. tohex(h4, 8)
    .. tohex(h5, 8)
    .. tohex(h6, 8)
    .. tohex(h7, 8)
end

return M
