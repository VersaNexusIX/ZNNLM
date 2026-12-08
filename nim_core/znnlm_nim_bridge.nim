{.push checks: on, boundChecks: on, overflowChecks: on, rangeChecks: on, stackTrace: on.}

import std/typetraits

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
    elemSize*: uint
    elemAlign*: uint32
    typeKind*: uint32
    owner*: uint32
    canary*: uint32
    epoch*: uint64
    mac*: array[32, uint8]

  ZnnlmCallResult*[T] {.exportc, bycopy.} = object
    ok*: bool
    errCode*: uint32
    canary*: uint32
    value*: T

proc znnlm_pin_slice_mac(address: uint, length: uint, elemSize: uint, elemAlign: uint32, typeKind: uint32, owner: uint32, epoch: uint64, mac: ptr array[32, uint8]): int32 {.importc, cdecl.}
proc znnlm_unpin_slice_checked(slot: int32, epoch: uint64): bool {.importc, cdecl.}
proc znnlm_lock_ptr_stripe(address: uint): uint {.importc, cdecl.}
proc znnlm_unlock_ptr_stripe(idx: uint) {.importc, cdecl.}

proc isSafePod[T](): bool {.compileTime.} =
  when T is ptr or T is ref or T is pointer or T is cstring or T is seq or T is string or T is proc or T is RootObj:
    false
  elif not compiles(sizeof(T)):
    false
  elif T is SomeNumber or T is bool:
    true
  elif T is array:
    isSafePod[elementType(default(T))]()
  elif T is object:
    var ok = true
    for _, v in fieldPairs(default(T)):
      if not isSafePod[typeof(v)]():
        ok = false
    ok
  else:
    false

proc fnvMix32(h: uint32, v: uint32): uint32 {.compileTime.} =
  (h xor v) * 0x01000193'u32

proc znnlmTypeKind[T](): uint32 {.compileTime.} =
  when not isSafePod[T]():
    0'u32
  else:
    var h = 0x811c9dc5'u32
    when T is bool:
      h = fnvMix32(h, 1'u32)
    elif T is SomeSignedInt:
      h = fnvMix32(h, 2'u32)
      h = fnvMix32(h, uint32(sizeof(T) * 8))
    elif T is SomeUnsignedInt:
      h = fnvMix32(h, 3'u32)
      h = fnvMix32(h, uint32(sizeof(T) * 8))
    elif T is SomeFloat:
      h = fnvMix32(h, 4'u32)
      h = fnvMix32(h, uint32(sizeof(T) * 8))
    elif T is array:
      h = fnvMix32(h, 5'u32)
      h = fnvMix32(h, uint32(len(default(T))))
      h = fnvMix32(h, znnlmTypeKind[elementType(default(T))]())
    elif T is object:
      h = fnvMix32(h, 6'u32)
      h = fnvMix32(h, uint32(sizeof(T)))
      h = fnvMix32(h, uint32(alignof(T)))
      var fcount = 0'u32
      for _, _ in fieldPairs(default(T)):
        inc fcount
      h = fnvMix32(h, fcount)
      var curOff = 0'u32
      for name, v in fieldPairs(default(T)):
        let fa = uint32(alignof(typeof(v)))
        if fa > 0'u32:
          let rem = curOff mod fa
          if rem != 0'u32:
            curOff += fa - rem
        when compiles(offsetOf(T, name)):
          if uint32(offsetOf(T, name)) != curOff:
            return 0'u32
        h = fnvMix32(h, curOff)
        h = fnvMix32(h, uint32(sizeof(typeof(v))))
        h = fnvMix32(h, fa)
        h = fnvMix32(h, znnlmTypeKind[typeof(v)]())
        curOff += uint32(sizeof(typeof(v)))
      let ta = uint32(alignof(T))
      if ta > 0'u32:
        let trem = curOff mod ta
        if trem != 0'u32:
          curOff += ta - trem
      if curOff != uint32(sizeof(T)):
        return 0'u32
    else:
      return 0'u32
    if h == 0'u32: 1'u32 else: h

proc znnlmValidateOwner*(owner: uint32): bool {.inline.} =
  owner == ZnnlmOwnerZig or owner == ZnnlmOwnerNim or owner == ZnnlmOwnerBorrowed

proc znnlmPinSlice[T](s: ZnnlmAbiSlice[T]): int32 {.inline.} =
  if s.canary != ZnnlmAbiMagic:
    return -1'i32
  if s.elemSize != uint(sizeof(T)) or s.elemAlign != uint32(alignof(T)):
    return -1'i32
  let tk = znnlmTypeKind[T]()
  if tk == 0'u32 or s.typeKind != tk:
    return -1'i32
  if not znnlmValidateOwner(s.owner):
    return -1'i32
  if s.length > uint(high(int)):
    return -1'i32
  if s.length > 0'u:
    if s.address < ZnnlmMinSafeAddr:
      return -1'i32
    if (s.address mod uint(alignof(T))) != 0'u:
      return -1'i32
    let elemSize = uint(sizeof(T))
    if elemSize == 0'u or s.length > (high(uint) div elemSize):
      return -1'i32
    let byteLen = s.length * elemSize
    if byteLen > high(uint) - s.address:
      return -1'i32
  var macCopy = s.mac
  znnlm_pin_slice_mac(s.address, s.length, s.elemSize, s.elemAlign, s.typeKind, s.owner, s.epoch, addr macCopy)

proc znnlmValidateSlice*[T](s: ZnnlmAbiSlice[T]): bool {.inline.} =
  let slot = znnlmPinSlice(s)
  if slot < 0'i32:
    return false
  znnlm_unpin_slice_checked(slot, s.epoch)

proc znnlmSafeRead*[T](s: ZnnlmAbiSlice[T], idx: uint): ZnnlmCallResult[T] =
  result.canary = ZnnlmAbiMagic
  let slot = znnlmPinSlice(s)
  if slot < 0'i32:
    result.ok = false
    result.errCode = 1
    return
  if idx >= s.length:
    discard znnlm_unpin_slice_checked(slot, s.epoch)
    result.ok = false
    result.errCode = 2
    return
  let elemAddr = s.address + idx * uint(sizeof(T))
  let stripe = znnlm_lock_ptr_stripe(elemAddr)
  defer:
    znnlm_unlock_ptr_stripe(stripe)
  try:
    let base = cast[ptr UncheckedArray[T]](s.address)
    result.value = base[idx]
    result.ok = znnlm_unpin_slice_checked(slot, s.epoch)
    result.errCode = if result.ok: 0'u32 else: 5'u32
  except CatchableError, Defect:
    discard znnlm_unpin_slice_checked(slot, s.epoch)
    result.ok = false
    result.errCode = 3

proc znnlmSafeSumU64*(s: ZnnlmAbiSlice[uint64]): ZnnlmCallResult[uint64] {.exportc, cdecl, dynlib.} =
  result.canary = ZnnlmAbiMagic
  let slot = znnlmPinSlice(s)
  if slot < 0'i32:
    result.ok = false
    result.errCode = 1
    return
  defer:
    if not znnlm_unpin_slice_checked(slot, s.epoch):
      result.ok = false
      result.errCode = 5
  try:
    let base = cast[ptr UncheckedArray[uint64]](s.address)
    var acc: uint64 = 0
    for i in 0'u ..< s.length:
      let elemAddr = s.address + i * uint(sizeof(uint64))
      let stripe = znnlm_lock_ptr_stripe(elemAddr)
      var val: uint64
      try:
        val = base[i]
      finally:
        znnlm_unlock_ptr_stripe(stripe)
      if high(uint64) - acc < val:
        result.ok = false
        result.errCode = 4
        return
      acc += val
    result.value = acc
    result.ok = true
    result.errCode = 0
  except CatchableError, Defect:
    result.ok = false
    result.errCode = 3

{.pop.}
