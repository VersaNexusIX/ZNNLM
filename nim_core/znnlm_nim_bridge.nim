{.push checks: on, boundChecks: on, overflowChecks: on, rangeChecks: on, stackTrace: on.}

const
  ZnnlmAbiMagic* = 0x5A4E4E4C'u32
  ZnnlmMinSafeAddr* = 4096'u
  ZnnlmOwnerZig* = 1'u32
  ZnnlmOwnerNim* = 2'u32
  ZnnlmOwnerBorrowed* = 3'u32

type
  ZnnlmAbiSlice*[T] {.exportc, bycopy.} = object
    address*: uint
    length*: uint
    owner*: uint32
    canary*: uint32

  ZnnlmCallResult*[T] {.exportc, bycopy.} = object
    ok*: bool
    errCode*: uint32
    canary*: uint32
    value*: T

proc znnlmValidateSlice*[T](s: ZnnlmAbiSlice[T]): bool {.inline.} =
  if s.canary != ZnnlmAbiMagic:
    return false
  if s.length > 0'u:
    if s.address < ZnnlmMinSafeAddr:
      return false
    if (s.address mod uint(alignof(T))) != 0'u:
      return false
  true

proc znnlmSafeRead*[T](s: ZnnlmAbiSlice[T], idx: uint): ZnnlmCallResult[T] =
  result.canary = ZnnlmAbiMagic
  if not znnlmValidateSlice(s):
    result.ok = false
    result.errCode = 1
    return
  if idx >= s.length:
    result.ok = false
    result.errCode = 2
    return
  try:
    let base = cast[ptr UncheckedArray[T]](s.address)
    result.value = base[idx]
    result.ok = true
    result.errCode = 0
  except CatchableError, Defect:
    result.ok = false
    result.errCode = 3

proc znnlmSafeSumU64*(s: ZnnlmAbiSlice[uint64]): ZnnlmCallResult[uint64] {.exportc, dynlib.} =
  result.canary = ZnnlmAbiMagic
  if not znnlmValidateSlice(s):
    result.ok = false
    result.errCode = 1
    return
  try:
    let base = cast[ptr UncheckedArray[uint64]](s.address)
    var acc: uint64 = 0
    for i in 0'u ..< s.length:
      if high(uint64) - acc < base[i]:
        result.ok = false
        result.errCode = 4
        return
      acc += base[i]
    result.value = acc
    result.ok = true
    result.errCode = 0
  except CatchableError, Defect:
    result.ok = false
    result.errCode = 3

{.pop.}
