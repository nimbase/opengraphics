## Layer effects: typed read-only views over `lfx2` (and legacy `lrFX`).
##
## Layout follows Adobe's spec via
## `references/photocraft/crates/io/src/effects_map.rs` (clean-room: layouts
## only, no copied code). `lfx2` is a 4-byte version followed by a versioned
## descriptor whose items are the effects below. `lrFX` is the legacy flat
## form and is preserved raw.
##
## Every effect keeps its descriptor. `Effect.kind` tells what it is;
## `common` carries enabled/blend/opacity; the rest is per-kind scalars.
## Nothing here rewrites a file; it only reads.

import std/math
import std/options

import ./descriptor
import ./error
import ./io
import ./layers

type
  EffectKind* {.pure.} = enum
    ekDropShadow, ekInnerShadow, ekOuterGlow, ekInnerGlow,
    ekBevelEmboss, ekSatin, ekColorOverlay, ekGradientOverlay,
    ekPatternOverlay, ekStroke, ekUnknown

  FxCommon* = object
    enabled*: bool
    blend*: string ## effect blend key, e.g. "Mltp"; "" when absent
    opacity*: float32 ## 0..1

  Effect* = object
    raw*: Descriptor
    key*: string ## descriptor key, e.g. "DrSh"
    common*: FxCommon
    case kind*: EffectKind
    of ekDropShadow, ekInnerShadow:
      distance*, size*, blur*: float32
      angle*: float32
      useGlobalLight*: bool
      spread*: float32 ## 0..1 choke/spread (`Ckmt` percent)
      color*: array[3, float32] ## 0..255 RGB (`Clr `, black when absent)
      knocksOut*: bool ## `layerConceals`, drop shadows only
    of ekOuterGlow, ekInnerGlow:
      glowSize*, glowBlur*: float32
      glowPrecise*: bool ## GlwT PrBL; precise needs exact distances, skipped
      glowSpread*: float32 ## 0..1 (`Ckmt` percent)
      glowRange*: float32 ## 0..1 (`Inpr` percent, default 50)
      glowColor*: array[3, float32] ## 0..255 RGB (`Clr `, black when absent)
      glowGradient*: bool ## `Grad` present; gradient paint from `glowStops`
      glowStops*: seq[tuple[pos: float32, r, g, b: float32]]
      glowOpacityStops*: seq[tuple[pos: float32, op: float32]]
      glowCenter*: bool ## inner only: `glwS` SrcC paints from the center
    of ekColorOverlay:
      overlayColor*: array[3, float32] ## 0..255 RGB (`Clr `, black when absent)
    of ekSatin:
      satinColor*: array[3, float32] ## 0..255 RGB (`Clr `, black when absent)
      satinAngle*: float32 ## `lagl`, default 19
      satinDistance*: float32 ## `Dstn` px, default 11
      satinSize*: float32 ## `blur` px, default 14
      satinInvert*: bool ## `Invr`
      satinAntiAlias*: bool ## `AntA`; no render effect yet
    of ekPatternOverlay:
      patName*: string ## `Ptrn Nm  `
      patId*: string ## `Ptrn Idnt`
      patScale*: float32 ## `Scl ` fraction, default 1
      patAngle*: float32 ## `Angl` degrees, default 0
      patLink*: bool ## `Algn`, default true
      patPhaseX*: float32 ## `phase Hrzn` px
      patPhaseY*: float32 ## `phase Vrtc` px
    of ekGradientOverlay:
      gradStops*: seq[tuple[pos: float32, r, g, b: float32]] ## color stops, pos 0..1
      gradOpacity*: seq[tuple[pos: float32, op: float32]] ## opacity stops, 0..1
      gradStyle*: string ## `Type` value id: "Rdl ", "Angl", "Rflc", "Dmnd", else linear
      gradAngle*: float32 ## `Angl` degrees, default 90
      gradScale*: float32 ## `Scl ` fraction, default 1
      gradReverse*: bool ## `Rvrs`
      gradAlign*: bool ## `Algn`, default true
      gradOffsetX*: float32 ## `Ofst Hrzn` fraction
      gradOffsetY*: float32 ## `Ofst Vrtc` fraction
      gradDither*: bool ## `Dthr`; parsed, no render effect yet
    of ekStroke:
      strokeSize*: float32 ## `Sz  ` in px, default 3
      strokePosition*: string ## "Outs", "InsF" or "CtrF" (`Styl`, default outside)
      strokeColor*: array[3, float32] ## 0..255 RGB (`Clr `, black when absent)
      strokeGradient*: bool ## gradient paint present (`PntT GrFl` or `Grad`)
      strokePattern*: bool ## pattern paint present (`PntT Ptrn` or `Ptrn`)
      strokeGradStops*: seq[tuple[pos: float32, r, g, b: float32]]
      strokeGradOpacity*: seq[tuple[pos: float32, op: float32]]
      strokeGradStyle*: string ## `Type` value id, else linear
      strokeGradAngle*: float32 ## `Angl` degrees, default 90
      strokeGradScale*: float32 ## `Scl ` fraction, default 1
      strokeGradReverse*: bool ## `Rvrs`
      strokeGradAlign*: bool ## `Algn`, default true
      strokeGradOffsetX*: float32
      strokeGradOffsetY*: float32
      strokePatName*: string ## `Ptrn Nm  `
      strokePatId*: string ## `Ptrn Idnt`
      strokePatScale*: float32 ## `Scl ` fraction, default 1
    of ekBevelEmboss:
      bevelStyle*: string ## `bvlS`: "OtrB", "Embs", "PlEb", "strokeEmboss", else inner
      bevelTechnique*: string ## `bvlT`: "PrBL" chisel hard, "Slmt" chisel soft, else smooth
      bevelDepth*: float32 ## `srgR` fraction, default 1
      bevelUp*: bool ## `bvlD` != "Out ", default true
      bevelSize*: float32 ## `blur` px, default 5
      bevelSoften*: float32 ## `Sftn` px, default 0
      bevelAngle*: float32 ## `lagl`, default 120
      bevelAltitude*: float32 ## `Lald` degrees, default 30
      bevelUseGlobalLight*: bool ## `uglg`; stored angle is used directly
      bevelGlossCustom*: bool ## `TrnS` present; non-linear gloss stays unpainted
      bevelHasContour*: bool ## `useShape`; shape contour stays unpainted
      bevelHasTexture*: bool ## `useTexture`; texture stays unpainted
      bevelHighlightBlend*: string
      bevelHighlightOpacity*: float32
      bevelHighlightColor*: array[3, float32] ## white when absent
      bevelShadowBlend*: string
      bevelShadowOpacity*: float32
      bevelShadowColor*: array[3, float32] ## black when absent
    of ekUnknown:
      discard

const
  EffectKinds*: array[10, tuple[single, multi: string]] = [
    ("DrSh", "dropShadowMulti"),
    ("IrSh", "innerShadowMulti"),
    ("OrGl", ""),
    ("IrGl", ""),
    ("ebbl", ""),
    ("ChFX", ""),
    ("SoFi", "solidFillMulti"),
    ("GrFl", "gradientFillMulti"),
    ("patternFill", ""),
    ("FrFX", "frameFXMulti"),
  ]

proc kindFor*(key: string): EffectKind =
  case key
  of "DrSh": ekDropShadow
  of "IrSh": ekInnerShadow
  of "OrGl": ekOuterGlow
  of "IrGl": ekInnerGlow
  of "ebbl": ekBevelEmboss
  of "ChFX": ekSatin
  of "SoFi": ekColorOverlay
  of "GrFl": ekGradientOverlay
  of "patternFill": ekPatternOverlay
  of "FrFX": ekStroke
  else: ekUnknown

proc commonOf(d: Descriptor, defBlend = "", defOpacity = 1.0f32): FxCommon =
  result.enabled = d.getBool("enab", true)
  let m = d.get("Md  ")
  if m.isSome and m.get().kind == vEnumerated:
    result.blend = m.get().valueId.asString()
  else:
    result.blend = defBlend
  let o = d.get("Opct")
  if o.isSome:
    case o.get().kind
    of vUnitFloat: result.opacity = float32(o.get().floatUnitValue / 100.0)
    of vDouble: result.opacity = float32(o.get().double / 100.0)
    of vInteger: result.opacity = float32(o.get().integer) / 100.0f32
    else: result.opacity = defOpacity
  else:
    result.opacity = defOpacity

proc numOf(d: Descriptor, key: string, default = 0.0f32): float32 =
  let v = d.get(key)
  if v.isNone: return default
  case v.get().kind
  of vDouble: float32(v.get().double)
  of vInteger: float32(v.get().integer)
  of vUnitFloat: float32(v.get().floatUnitValue)
  else: default

proc parseGradientStops*(d: Descriptor): tuple[
    color: seq[tuple[pos: float32, r, g, b: float32]],
    opacity: seq[tuple[pos: float32, op: float32]]] =
  ## Color and opacity stops of a `Grad` (`Grdn`) descriptor, positions
  ## 0..1 (`Lctn` 0..4096). Shared by gradient overlays and gradient glows.
  result.color = @[]
  result.opacity = @[]
  let gd = d.getDescriptor("Grad")
  if gd.isNone: return
  let g = gd.get()
  for it in g.items:
    if it.value.kind != vList: continue
    for sv in it.value.items:
      let sd =
        if sv.kind == vDescriptor: sv.descriptor
        elif sv.kind == vGlobalObject: sv.globalObject
        else: continue
      let loc = sd.get("Lctn")
      if loc.isNone or loc.get().kind != vInteger: continue
      let pos = float32(loc.get().integer) / 4096.0f32
      let cc = sd.getDescriptor("Clr ")
      if cc.isSome and cc.get().classId.asString() == "RGBC":
        let cdesc = cc.get()
        result.color.add((pos, cdesc.getDouble("Rd  ", 0.0).float32,
          cdesc.getDouble("Grn ", 0.0).float32,
          cdesc.getDouble("Bl  ", 0.0).float32))
        continue
      let op = sd.get("Opct")
      if op.isSome and op.get().kind == vUnitFloat:
        result.opacity.add((pos, float32(op.get().floatUnitValue / 100.0)))

proc parseGradientLayout*(d: Descriptor): tuple[
    style: string, angle, scale: float32, reverse, align: bool,
    ox, oy: float32] =
  ## Gradient placement scalars shared by gradient overlays and gradient
  ## strokes: `Type`, `Angl` (default 90), `Scl ` (default 1), `Rvrs`,
  ## `Algn` (default true) and the `Ofst` fractions.
  let ty = d.get("Type")
  result.style =
    if ty.isSome and ty.get().kind == vEnumerated: ty.get().valueId.asString()
    else: ""
  result.angle = numOf(d, "Angl", 90.0)
  result.scale = numOf(d, "Scl ", 100.0) / 100.0f32
  result.reverse = d.getBool("Rvrs", false)
  result.align = d.getBool("Algn", true)
  result.ox = 0.0f32
  result.oy = 0.0f32
  let ofs = d.getDescriptor("Ofst")
  if ofs.isSome:
    let o = ofs.get()
    let hx = o.get("Hrzn")
    if hx.isSome and hx.get().kind == vUnitFloat:
      result.ox = float32(hx.get().floatUnitValue / 100.0)
    let vy = o.get("Vrtc")
    if vy.isSome and vy.get().kind == vUnitFloat:
      result.oy = float32(vy.get().floatUnitValue / 100.0)

proc parseOne(key: string, d: Descriptor): Option[Effect] =
  let k = kindFor(key)
  let c =
    if k in {ekDropShadow, ekInnerShadow, ekOuterGlow, ekInnerGlow}:
      commonOf(d, "Mltp", 0.75f32)
    elif k == ekSatin:
      commonOf(d, "Mltp", 0.5f32)
    else:
      commonOf(d)
  case k
  of ekDropShadow, ekInnerShadow:
    var col = [0.0f32, 0.0f32, 0.0f32]
    let cd = d.getDescriptor("Clr ")
    if cd.isSome and cd.get().classId.asString() == "RGBC":
      let cc = cd.get()
      col = [cc.getDouble("Rd  ", 0.0).float32,
        cc.getDouble("Grn ", 0.0).float32, cc.getDouble("Bl  ", 0.0).float32]
    some(Effect(raw: d, key: key, kind: k, common: c,
      distance: numOf(d, "Dstn", 5.0),
      size: numOf(d, "blur", numOf(d, "Sz  ", 5.0)),
      blur: numOf(d, "blur", 5.0),
      angle: numOf(d, "lagl", numOf(d, "Angl", 120.0)),
      useGlobalLight: d.getBool("uglg", d.getBool("useGlobalAngle", true)),
      spread: clamp(numOf(d, "Ckmt") / 100.0f32, 0.0f32, 1.0f32),
      color: col,
      knocksOut: k == ekDropShadow and d.getBool("layerConceals", true)))
  of ekOuterGlow, ekInnerGlow:
    var col = [0.0f32, 0.0f32, 0.0f32]
    let cd = d.getDescriptor("Clr ")
    if cd.isSome and cd.get().classId.asString() == "RGBC":
      let cc = cd.get()
      col = [cc.getDouble("Rd  ", 0.0).float32,
        cc.getDouble("Grn ", 0.0).float32, cc.getDouble("Bl  ", 0.0).float32]
    let gt = d.get("GlwT")
    let gs = d.get("glwS")
    let gstops = parseGradientStops(d)
    some(Effect(raw: d, key: key, kind: k, common: c,
      glowSize: numOf(d, "Sz  ", 5.0), glowBlur: numOf(d, "blur", 5.0),
      glowPrecise: gt.isSome and gt.get().kind == vEnumerated and
        gt.get().valueId.asString() == "PrBL",
      glowSpread: clamp(numOf(d, "Ckmt") / 100.0f32, 0.0f32, 1.0f32),
      glowRange: numOf(d, "Inpr", 50.0) / 100.0f32,
      glowColor: col,
      glowGradient: d.get("Grad").isSome,
      glowStops: gstops.color, glowOpacityStops: gstops.opacity,
      glowCenter: k == ekInnerGlow and gs.isSome and
        gs.get().kind == vEnumerated and gs.get().valueId.asString() == "SrcC"))
  of ekColorOverlay:
    var col = [0.0f32, 0.0f32, 0.0f32]
    let cd = d.getDescriptor("Clr ")
    if cd.isSome and cd.get().classId.asString() == "RGBC":
      let cc = cd.get()
      col = [cc.getDouble("Rd  ", 0.0).float32,
        cc.getDouble("Grn ", 0.0).float32, cc.getDouble("Bl  ", 0.0).float32]
    some(Effect(raw: d, key: key, kind: k, common: c, overlayColor: col))
  of ekSatin:
    var col = [0.0f32, 0.0f32, 0.0f32]
    let cd = d.getDescriptor("Clr ")
    if cd.isSome and cd.get().classId.asString() == "RGBC":
      let cc = cd.get()
      col = [cc.getDouble("Rd  ", 0.0).float32,
        cc.getDouble("Grn ", 0.0).float32, cc.getDouble("Bl  ", 0.0).float32]
    some(Effect(raw: d, key: key, kind: k, common: c,
      satinColor: col,
      satinAngle: numOf(d, "lagl", numOf(d, "Angl", 19.0)),
      satinDistance: numOf(d, "Dstn", 11.0),
      satinSize: numOf(d, "blur", numOf(d, "Sz  ", 14.0)),
      satinInvert: d.getBool("Invr", false),
      satinAntiAlias: d.getBool("AntA", false)))
  of ekPatternOverlay:
    var name = ""
    var id = ""
    let pd = d.getDescriptor("Ptrn")
    if pd.isSome:
      name = pd.get().getText("Nm  ")
      id = pd.get().getText("Idnt")
    var phx = 0.0f32
    var phy = 0.0f32
    let ph = d.getDescriptor("phase")
    if ph.isSome:
      let p = ph.get()
      let hx = p.get("Hrzn")
      if hx.isSome:
        case hx.get().kind
        of vDouble: phx = float32(hx.get().double)
        of vInteger: phx = float32(hx.get().integer)
        of vUnitFloat: phx = float32(hx.get().floatUnitValue)
        else: discard
      let vy = p.get("Vrtc")
      if vy.isSome:
        case vy.get().kind
        of vDouble: phy = float32(vy.get().double)
        of vInteger: phy = float32(vy.get().integer)
        of vUnitFloat: phy = float32(vy.get().floatUnitValue)
        else: discard
    some(Effect(raw: d, key: key, kind: k, common: c,
      patName: name, patId: id,
      patScale: numOf(d, "Scl ", 100.0) / 100.0f32,
      patAngle: numOf(d, "Angl", 0.0),
      patLink: d.getBool("Algn", true),
      patPhaseX: phx, patPhaseY: phy))
  of ekBevelEmboss:
    proc rgbOf(d: Descriptor, key: string,
        default: array[3, float32]): array[3, float32] =
      let cd = d.getDescriptor(key)
      if cd.isSome and cd.get().classId.asString() == "RGBC":
        let cc = cd.get()
        return [cc.getDouble("Rd  ", float64(default[0])).float32,
          cc.getDouble("Grn ", float64(default[1])).float32,
          cc.getDouble("Bl  ", float64(default[2])).float32]
      default
    proc commonOfKey(d: Descriptor, blendKey, opKey, defBlend: string,
        defOp: float32): tuple[blend: string, op: float32] =
      let m = d.get(blendKey)
      let b =
        if m.isSome and m.get().kind == vEnumerated: m.get().valueId.asString()
        else: defBlend
      (b, numOf(d, opKey, defOp * 100.0f32) / 100.0f32)
    let st = d.get("bvlS")
    let styleId =
      if st.isSome and st.get().kind == vEnumerated: st.get().valueId.asString()
      else: ""
    let tq = d.get("bvlT")
    let techId =
      if tq.isSome and tq.get().kind == vEnumerated: tq.get().valueId.asString()
      else: ""
    let dr = d.get("bvlD")
    let (hiBlend, hiOp) = commonOfKey(d, "hglM", "hglO", "Scrn", 0.75f32)
    let (shBlend, shOp) = commonOfKey(d, "sdwM", "sdwO", "Mltp", 0.75f32)
    some(Effect(raw: d, key: key, kind: k, common: c,
      bevelStyle: styleId, bevelTechnique: techId,
      bevelDepth: numOf(d, "srgR", 100.0) / 100.0f32,
      bevelUp: dr.isNone or
        not (dr.get().kind == vEnumerated and dr.get().valueId.asString() == "Out "),
      bevelSize: numOf(d, "blur", 5.0),
      bevelSoften: numOf(d, "Sftn", 0.0),
      bevelAngle: numOf(d, "lagl", numOf(d, "Angl", 120.0)),
      bevelAltitude: numOf(d, "Lald", 30.0),
      bevelUseGlobalLight: d.getBool("uglg",
        d.getBool("useGlobalAngle", true)),
      bevelGlossCustom: d.getDescriptor("TrnS").isSome,
      bevelHasContour: d.getBool("useShape", false),
      bevelHasTexture: d.getBool("useTexture", false),
      bevelHighlightBlend: hiBlend, bevelHighlightOpacity: hiOp,
      bevelHighlightColor: rgbOf(d, "hglC", [255.0f32, 255.0f32, 255.0f32]),
      bevelShadowBlend: shBlend, bevelShadowOpacity: shOp,
      bevelShadowColor: rgbOf(d, "sdwC", [0.0f32, 0.0f32, 0.0f32])))
  of ekGradientOverlay:
    let gstops = parseGradientStops(d)
    let lay = parseGradientLayout(d)
    some(Effect(raw: d, key: key, kind: k, common: c,
      gradStops: gstops.color, gradOpacity: gstops.opacity,
      gradStyle: lay.style,
      gradAngle: lay.angle,
      gradScale: lay.scale,
      gradReverse: lay.reverse,
      gradAlign: lay.align,
      gradOffsetX: lay.ox, gradOffsetY: lay.oy,
      gradDither: d.getBool("Dthr", false)))
  of ekStroke:
    var col = [0.0f32, 0.0f32, 0.0f32]
    let cd = d.getDescriptor("Clr ")
    if cd.isSome and cd.get().classId.asString() == "RGBC":
      let cc = cd.get()
      col = [cc.getDouble("Rd  ", 0.0).float32,
        cc.getDouble("Grn ", 0.0).float32, cc.getDouble("Bl  ", 0.0).float32]
    let pt = d.get("PntT")
    let paintId =
      if pt.isSome and pt.get().kind == vEnumerated: pt.get().valueId.asString()
      else: ""
    let st = d.get("Styl")
    let pos =
      if st.isSome and st.get().kind == vEnumerated:
        case st.get().valueId.asString()
        of "InsF": "InsF"
        of "CtrF": "CtrF"
        else: "Outs"
      else: "Outs"
    let hasGrad = paintId == "GrFl" or d.get("Grad").isSome
    let hasPat = paintId == "Ptrn" or d.get("Ptrn").isSome
    let gstops = parseGradientStops(if hasGrad: d else: newDescriptor("null"))
    let glay = parseGradientLayout(if hasGrad: d else: newDescriptor("null"))
    var pname = ""
    var pid = ""
    let pd = d.getDescriptor("Ptrn")
    if pd.isSome:
      pname = pd.get().getText("Nm  ")
      pid = pd.get().getText("Idnt")
    some(Effect(raw: d, key: key, kind: k, common: c,
      strokeSize: numOf(d, "Sz  ", 3.0),
      strokePosition: pos,
      strokeColor: col,
      strokeGradient: hasGrad, strokePattern: hasPat,
      strokeGradStops: gstops.color, strokeGradOpacity: gstops.opacity,
      strokeGradStyle: glay.style, strokeGradAngle: glay.angle,
      strokeGradScale: glay.scale, strokeGradReverse: glay.reverse,
      strokeGradAlign: glay.align,
      strokeGradOffsetX: glay.ox, strokeGradOffsetY: glay.oy,
      strokePatName: pname, strokePatId: pid,
      strokePatScale: numOf(d, "Scl ", 100.0) / 100.0f32))
  else:
    some(Effect(raw: d, key: key, kind: k))

proc effectsFromDescriptor*(d: Descriptor): tuple[master: bool, effects: seq[Effect]] =
  let m = d.get("masterFXSwitch")
  result.master = not (m.isSome and m.get().kind == vBoolean and not m.get().boolean)
  result.effects = @[]
  for (single, multi) in EffectKinds:
    if multi.len > 0:
      let v = d.get(multi)
      if v.isSome and v.get().kind == vList:
        for it in v.get().items:
          if it.kind == vDescriptor:
            let e = parseOne(single, it.descriptor)
            if e.isSome: result.effects.add(e.get())
          elif it.kind == vGlobalObject:
            let e = parseOne(single, it.globalObject)
            if e.isSome: result.effects.add(e.get())
        continue
    let v = d.get(single)
    if v.isSome:
      if v.get().kind == vDescriptor:
        let e = parseOne(single, v.get().descriptor)
        if e.isSome: result.effects.add(e.get())
      elif v.get().kind == vGlobalObject:
        let e = parseOne(single, v.get().globalObject)
        if e.isSome: result.effects.add(e.get())

proc parseLfx2*(data: Span): Option[tuple[master: bool, effects: seq[Effect]]] =
  ## `lfx2` payload: 4-byte version, then a versioned descriptor.
  if data.len < 8: return none(tuple[master: bool, effects: seq[Effect]])
  try:
    let vd = parseVersionedDescriptor(data.slice(4, data.len))
    some(effectsFromDescriptor(vd.descriptor))
  except PsdError:
    none(tuple[master: bool, effects: seq[Effect]])

proc effectsOf*(layer: LayerRecord): Option[tuple[master: bool, effects: seq[Effect]]] =
  ## The layer's `lfx2` effects, or `none` when absent/unreadable.
  ## `lmfx` (mask effects) supersedes and stays raw; legacy `lrFX` is raw-only.
  let b = layer.getBlock("lfx2")
  if b.isNone: return none(tuple[master: bool, effects: seq[Effect]])
  parseLfx2(b.get().data)

proc effectsReferencePoint*(l: LayerRecord): Option[tuple[x, y: float64]] =
  ## The layer's effects reference point (`fxrp`): two big-endian f64, x
  ## then y. Linked pattern overlays anchor their tiling here; without it
  ## they anchor at the layer's top-left. `none` when absent or short.
  let b = l.getBlock("fxrp")
  if b.isNone or b.get().data.len < 16:
    return none(tuple[x, y: float64])
  try:
    var r = initReader(b.get().data)
    some((x: r.readF64BE(), y: r.readF64BE()))
  except PsdError:
    none(tuple[x, y: float64])

proc hasEffects*(layer: LayerRecord): bool {.inline.} =
  layer.getBlock("lfx2").isSome or layer.getBlock("lrFX").isSome or
    layer.getBlock("lmfx").isSome

proc isKnownEffectsKey*(key: string): bool =
  for (s, m) in EffectKinds:
    if key == s or (m.len > 0 and key == m): return true
  key in ["masterFXSwitch", "Scl ", "numModifyingFX"]
