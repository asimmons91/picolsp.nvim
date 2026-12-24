local t = require("tests.harness")
local download = require("picolsp.download")
local sha256 = require("picolsp.sha256")

t.test("default deps sha256 hashes binary data across Neovim versions", function()
  t.eq(
    download.default_deps().sha256("a\0b"),
    "59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138",
    "NUL byte via default deps"
  )
end)

t.test("pure-Lua SHA-256 handles binary and padded inputs", function()
  t.eq(
    sha256.hex(""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "empty string"
  )
  t.eq(
    sha256.hex("abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "abc"
  )
  t.eq(
    sha256.hex("a\0b"),
    "59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138",
    "NUL byte"
  )
  t.eq(
    sha256.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
    "multi-block padding"
  )
end)
