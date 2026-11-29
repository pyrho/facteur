-- upvalues-synth.lua: known-answer file for upvalues.js --selftest (QM-009 round 2).
-- Each probe has a "-- probe: <name>" marker on the line BEFORE the function header that is measured;
-- do not insert lines between a marker and its function, and keep one probed function per line.
local a1,a2,a3,a4,a5,a6,a7,a8,a9,a10
local a11,a12,a13,a14,a15,a16,a17,a18,a19,a20
local a21,a22,a23,a24,a25,a26,a27,a28,a29,a30
local a31,a32,a33,a34,a35,a36,a37,a38,a39,a40
local a41,a42,a43,a44,a45,a46,a47,a48,a49,a50
local a51,a52,a53,a54,a55,a56,a57,a58,a59,a60
local a61
-- probe: ok60
local function ok60()
  return a1+a2+a3+a4+a5+a6+a7+a8+a9+a10+a11+a12+a13+a14+a15+a16+a17+a18+a19+a20
   +a21+a22+a23+a24+a25+a26+a27+a28+a29+a30+a31+a32+a33+a34+a35+a36+a37+a38+a39+a40
   +a41+a42+a43+a44+a45+a46+a47+a48+a49+a50+a51+a52+a53+a54+a55+a56+a57+a58+a59+a60
end
-- probe: bad61
local function bad61()
  return a1+a2+a3+a4+a5+a6+a7+a8+a9+a10+a11+a12+a13+a14+a15+a16+a17+a18+a19+a20
   +a21+a22+a23+a24+a25+a26+a27+a28+a29+a30+a31+a32+a33+a34+a35+a36+a37+a38+a39+a40
   +a41+a42+a43+a44+a45+a46+a47+a48+a49+a50+a51+a52+a53+a54+a55+a56+a57+a58+a59+a60+a61
end
-- probe: outer
local function outer()
  -- probe: inner
  return function() return a1+a2+a3 end
end
-- probe: shadowouter
local function shadowouter()
  local a1 = 1
  -- probe: shadowinner
  return function() return a1 + a2 end
end
-- probe: globals
local function globals() return print(x, y, z) end
-- probe: method
function globals.m(self) return self end
