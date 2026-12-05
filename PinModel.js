.pragma library

var MIN_PIN_LENGTH = 4
var MAX_PIN_LENGTH = 12
var DEFAULT_PIN_LENGTH = 4
var MAX_PIN_FAILURES = 5

function clampLength(value) {
  var n = parseInt(value, 10)
  if (isNaN(n)) return DEFAULT_PIN_LENGTH
  if (n < MIN_PIN_LENGTH) return MIN_PIN_LENGTH
  if (n > MAX_PIN_LENGTH) return MAX_PIN_LENGTH
  return n
}

function parseConfig(text) {
  var result = {
    enabled: true,
    pinLength: DEFAULT_PIN_LENGTH,
    autoSubmit: true,
    lockOnBoot: false
  }

  var raw = String(text || "").trim()
  if (!raw) return result

  try {
    var parsed = JSON.parse(raw)
    if (parsed && typeof parsed === "object") {
      if (typeof parsed.enabled === "boolean") result.enabled = parsed.enabled
      if (parsed.pinLength !== undefined) result.pinLength = clampLength(parsed.pinLength)
      if (typeof parsed.autoSubmit === "boolean") result.autoSubmit = parsed.autoSubmit
      if (typeof parsed.lockOnBoot === "boolean") result.lockOnBoot = parsed.lockOnBoot
    }
  } catch (e) {
    // Keep safe defaults on malformed config.
  }

  return result
}

function digitFromKey(key) {
  // Qt.Key_0 = 0x30 .. Qt.Key_9 = 0x39
  if (key >= 0x30 && key <= 0x39) return String(key - 0x30)
  return ""
}
