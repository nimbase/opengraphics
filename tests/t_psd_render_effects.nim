## Drop-shadow compositing: offset, spread, blur, knockout, blend.
##
## Synthetic layers with hand-built `lfx2` descriptors (the writer grammar
## from `t_psd_effects`); expectations come from an independent transcription
## of the reference map math (see `/tmp/shadow_oracle.py` during development).

import std/options
import std/unittest
import ../src/opengraphics/psd
import ./psd_support

proc spanBytes(s: Span): seq[byte] =
  let t = s.clone
  result = newSeq[byte](t.len)
  for i, c in t: result[i] = byte(c)

proc pxLayer(name: string, top, left, bottom, right: int32,
    r, g, b: byte, a: byte = 255,
    extra: seq[tuple[key: string, payload: seq[byte]]] = @[]): TestLayerSpec =
  let w = int(right - left)
  let h = int(bottom - top)
  var planes = @[newSeq[byte](w * h), newSeq[byte](w * h),
    newSeq[byte](w * h)]
  for i in 0 ..< w * h:
    planes[0][i] = r
    planes[1][i] = g
    planes[2][i] = b
  var ids = @[int16(0), 1, 2]
  if a != 255:
    planes.add(newSeq[byte](w * h))
    for i in 0 ..< w * h: planes[3][i] = a
    ids.add(int16(-1))
  TestLayerSpec(name: name, top: top, left: left, bottom: bottom,
    right: right, planes: planes, channelIds: ids, useRle: false,
    blendKey: "norm", opacity: 255, clipping: 0, flags: 0, lsct: -1,
    lsdk: -1, extra: extra)

proc shadowFx(angle, dist, size, spread: float64,
    color: array[3, float64], opacity = 100.0, blend = "Nrml",
    enabled = true, master = true): seq[byte] =
  var sh = newDescriptor("DrSh")
  discard sh.add("enab", boolValue(enabled))
  discard sh.add("Md  ", enumValue("BlnM", blend))
  discard sh.add("Opct", unitFloatValue("#Prc", opacity))
  discard sh.add("lagl", doubleValue(angle))
  discard sh.add("Dstn", doubleValue(dist))
  discard sh.add("blur", doubleValue(size))
  discard sh.add("Ckmt", doubleValue(spread * 100.0))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard sh.add("Clr ", descriptorValue(clr))
  discard sh.add("useGlobalAngle", boolValue(false))
  var top = newDescriptor("null")
  if not master:
    discard top.add("masterFXSwitch", boolValue(false))
  discard top.add("DrSh", descriptorValue(sh))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

proc docOfFx(specs: seq[TestLayerSpec], w = 2, h = 1): Document =
  let p = newSeq[byte](w * h)
  readPsdBytes(buildPsd(w, h, 3, @[p, p, p], layers = specs))

test "hard offset shadow lands beside the layer":
  # Angle 180, distance 1: shadow one pixel right, size 0 blurs nothing.
  let fx = shadowFx(180, 1, 0, 0, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
    extra = @[("lfx2", fx)])], 3, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 0).a == 0

test "multiply shadow blends with the backdrop":
  # Red shadow over a blue base multiplies to black; a normal one stays red.
  let fx = shadowFx(180, 1, 0, 0, [255.0, 0, 0], blend = "Mltp")
  let doc = docOfFx(@[
    pxLayer("blue", 0, 0, 1, 2, 0, 0, 255),
    pxLayer("wht", 0, 0, 1, 1, 255, 255, 255, extra = @[("lfx2", fx)]),
  ])
  let img = renderDocument(doc)
  check img.getPixel(1, 0) == Rgba(r: 0, g: 0, b: 0, a: 255)

test "tinted shadow keeps its color":
  let fx = shadowFx(180, 1, 0, 0, [255.0, 0, 0])
  let doc = docOfFx(@[
    pxLayer("wht", 0, 0, 1, 1, 255, 255, 255, extra = @[("lfx2", fx)]),
  ])
  check renderDocument(doc).getPixel(1, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)

test "knockout cuts the shadow under translucent pixels":
  # White at alpha 128 with a black contact shadow: the shadow is cut by
  # the shape, then the layer blends over, giving (205,205,205,159).
  let fx = shadowFx(180, 0, 0, 0, [0.0, 0, 0])
  let doc = docOfFx(@[
    pxLayer("wht", 0, 0, 1, 1, 255, 255, 255, 128,
      extra = @[("lfx2", fx)]),
  ])
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 205, g: 205, b: 205, a: 159)

test "blurred shadow falls off with distance":
  let fx = shadowFx(180, 0, 4, 0, [0.0, 0, 0])
  var specs = @[pxLayer("blk", 2, 2, 3, 3, 0, 0, 0,
    extra = @[("lfx2", fx)])]
  let doc = docOfFx(specs, 5, 5)
  let img = renderDocument(doc)
  check img.getPixel(2, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(3, 2) == Rgba(r: 0, g: 0, b: 0, a: 10)
  check img.getPixel(4, 2) == Rgba(r: 0, g: 0, b: 0, a: 7)
  check img.getPixel(2, 1) == Rgba(r: 0, g: 0, b: 0, a: 10)
  check img.getPixel(1, 1) == Rgba(r: 0, g: 0, b: 0, a: 9)

test "spread grows the shape before blurring":
  # Size 2 at full spread dilates by 2 with no blur: a 5x5 block.
  let fx = shadowFx(180, 0, 2, 1, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(3, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 1) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(0, 0).a == 0

test "disabled shadow paints nothing":
  let fx = shadowFx(180, 1, 0, 0, [0.0, 0, 0], enabled = false)
  let doc = docOfFx(@[pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
    extra = @[("lfx2", fx)])], 3, 1)
  check renderDocument(doc).getPixel(1, 0).a == 0

test "master switch off paints nothing":
  let fx = shadowFx(180, 1, 0, 0, [0.0, 0, 0], master = false)
  let doc = docOfFx(@[pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
    extra = @[("lfx2", fx)])], 3, 1)
  check renderDocument(doc).getPixel(1, 0).a == 0

# --- outer glow -----------------------------------------------------------------

proc gradDesc(stops: seq[tuple[pos: float64, r, g, b: float64]]): Descriptor =
  var grad = newDescriptor("Grdn")
  var clrs: seq[Value] = @[]
  for s in stops:
    var stop = newDescriptor("Clrt")
    var clr = newDescriptor("RGBC")
    discard clr.add("Rd  ", doubleValue(s.r))
    discard clr.add("Grn ", doubleValue(s.g))
    discard clr.add("Bl  ", doubleValue(s.b))
    discard stop.add("Clr ", descriptorValue(clr))
    discard stop.add("Lctn", intValue(int32(s.pos * 4096.0)))
    clrs.add(descriptorValue(stop))
  if clrs.len > 0:
    discard grad.add("Clrt", listValue(clrs))
  grad

proc glowFx(size, spread, rng: float64, color: array[3, float64],
    opacity = 100.0, blend = "", precise = false,
    gradient = false,
    gstops: seq[tuple[pos: float64, r, g, b: float64]] = @[]): seq[byte] =
  var gl = newDescriptor("OrGl")
  discard gl.add("enab", boolValue(true))
  if blend.len > 0:
    discard gl.add("Md  ", enumValue("BlnM", blend))
  if opacity >= 0.0:
    discard gl.add("Opct", unitFloatValue("#Prc", opacity))
  discard gl.add("blur", doubleValue(size))
  discard gl.add("Ckmt", doubleValue(spread * 100.0))
  discard gl.add("Inpr", doubleValue(rng * 100.0))
  if precise:
    discard gl.add("GlwT", enumValue("GlwT", "PrBL"))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard gl.add("Clr ", descriptorValue(clr))
  if gradient:
    discard gl.add("Grad", descriptorValue(gradDesc(gstops)))
  var top = newDescriptor("null")
  discard top.add("OrGl", descriptorValue(gl))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "outer glow hugs the shape":
  let fx = glowFx(2, 0, 0.5, [0.0, 0, 0], blend = "Nrml")
  let doc = docOfFx(@[pxLayer("blk", 2, 2, 3, 3, 0, 0, 0,
    extra = @[("lfx2", fx)])], 5, 5)
  let img = renderDocument(doc)
  check img.getPixel(2, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 2) == Rgba(r: 0, g: 0, b: 0, a: 17)
  check img.getPixel(3, 2) == Rgba(r: 0, g: 0, b: 0, a: 17)
  check img.getPixel(2, 1) == Rgba(r: 0, g: 0, b: 0, a: 17)
  check img.getPixel(0, 0).a == 0

test "outer glow spread reaches further":
  let fx = glowFx(4, 0.5, 0.5, [0.0, 0, 0], blend = "Nrml")
  let doc = docOfFx(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(3, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(4, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(5, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(6, 3) == Rgba(r: 0, g: 0, b: 0, a: 159)

test "screen glow blends with the backdrop":
  # Same soft edge as the black glow (coverage 17/255): screened over blue
  # at that strength gives dim magenta, opaque.
  let fx = glowFx(2, 0, 0.5, [255.0, 0, 0], blend = "Scrn")
  let doc = docOfFx(@[
    pxLayer("blue", 0, 0, 1, 2, 0, 0, 255),
    pxLayer("wht", 0, 0, 1, 1, 255, 255, 255, extra = @[("lfx2", fx)]),
  ])
  check renderDocument(doc).getPixel(1, 0) ==
    Rgba(r: 17, g: 0, b: 255, a: 255)

test "glow defaults to screen at 75 percent":
  # No Md/Opct keys: the reference defaults apply and the neighbor glows.
  let fx = glowFx(2, 0, 0.5, [0.0, 0, 0], opacity = -1.0)
  let doc = docOfFx(@[pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
    extra = @[("lfx2", fx)])], 3, 1)
  check renderDocument(doc).getPixel(1, 0).a > 0

test "precise glow paints the hard edge":
  # A 1px layer with a size-2 precise glow: the adjacent pixel is inside
  # the solid part of the falloff, so it paints opaque.
  let fx = glowFx(2, 0, 0.5, [0.0, 0, 0], blend = "Nrml", precise = true)
  let doc = docOfFx(@[pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
    extra = @[("lfx2", fx)])], 3, 1)
  check renderDocument(doc).getPixel(1, 0) == Rgba(r: 0, g: 0, b: 0, a: 170)

test "gradient glow paints the hard edge":
  # Empty Grad means the default black-white gradient.
  let fx = glowFx(2, 0, 0.5, [0.0, 0, 0], blend = "Nrml", gradient = true)
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 1, 3, 255, 255, 255),
    pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
      extra = @[("lfx2", fx)])], 3, 1)
  check renderDocument(doc).getPixel(1, 0) ==
    Rgba(r: 251, g: 251, b: 251, a: 255)

test "outer gradient glow runs white to black":
  let bw = @[(0.0, 0.0, 0.0, 0.0), (1.0, 255.0, 255.0, 255.0)]
  let fx = glowFx(3, 0, 0.5, [0.0, 0, 0], blend = "Nrml", gradient = true,
    gstops = bw)
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 11, 11, 255, 255, 255),
    pxLayer("wht", 4, 4, 7, 7, 255, 255, 255,
      extra = @[("lfx2", fx)])], 11, 11)
  let img = renderDocument(doc)
  check img.getPixel(1, 5) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 5) == Rgba(r: 225, g: 225, b: 225, a: 255)
  check img.getPixel(3, 5) == Rgba(r: 123, g: 123, b: 123, a: 255)

test "precise outer gradient glow ramps linearly":
  let bw = @[(0.0, 0.0, 0.0, 0.0), (1.0, 255.0, 255.0, 255.0)]
  let fx = glowFx(3, 0, 0.5, [0.0, 0, 0], blend = "Nrml", precise = true,
    gradient = true, gstops = bw)
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 11, 11, 255, 255, 255),
    pxLayer("wht", 4, 4, 7, 7, 255, 255, 255,
      extra = @[("lfx2", fx)])], 11, 11)
  let img = renderDocument(doc)
  check img.getPixel(1, 5) == Rgba(r: 191, g: 191, b: 191, a: 255)
  check img.getPixel(2, 5) == Rgba(r: 128, g: 128, b: 128, a: 255)
  check img.getPixel(3, 5) == Rgba(r: 64, g: 64, b: 64, a: 255)

test "disabled glow paints nothing":
  var gl = newDescriptor("OrGl")
  discard gl.add("enab", boolValue(false))
  var top = newDescriptor("null")
  discard top.add("OrGl", descriptorValue(gl))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  let fx = spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))
  let doc = docOfFx(@[pxLayer("blk", 0, 0, 1, 1, 0, 0, 0,
    extra = @[("lfx2", fx)])], 3, 1)
  check renderDocument(doc).getPixel(1, 0).a == 0

# --- color overlay --------------------------------------------------------------

proc overlayFx(color: array[3, float64], opacity = 100.0,
    blend = "Nrml", enabled = true, master = true): seq[byte] =
  var so = newDescriptor("SoFi")
  discard so.add("enab", boolValue(enabled))
  discard so.add("Md  ", enumValue("BlnM", blend))
  discard so.add("Opct", unitFloatValue("#Prc", opacity))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard so.add("Clr ", descriptorValue(clr))
  var top = newDescriptor("null")
  if not master:
    discard top.add("masterFXSwitch", boolValue(false))
  discard top.add("SoFi", descriptorValue(so))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

proc overlayMulti(items: seq[Descriptor]): seq[byte] =
  var top = newDescriptor("null")
  var vals: seq[Value] = @[]
  for it in items:
    vals.add(descriptorValue(it))
  discard top.add("solidFillMulti", listValue(vals))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

proc overlayItem(color: array[3, float64], opacity = 100.0,
    blend = "Nrml"): Descriptor =
  var so = newDescriptor("SoFi")
  discard so.add("enab", boolValue(true))
  discard so.add("Md  ", enumValue("BlnM", blend))
  discard so.add("Opct", unitFloatValue("#Prc", opacity))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard so.add("Clr ", descriptorValue(clr))
  so

test "color overlay replaces opaque pixels":
  let fx = overlayFx([0.0, 0, 255])
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 1, 255, 0, 0,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 0, g: 0, b: 255, a: 255)

test "color overlay scales with its opacity":
  let fx = overlayFx([0.0, 0, 255], 50.0)
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 1, 255, 0, 0,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 127, g: 0, b: 128, a: 255)

test "color overlay keeps the layer alpha":
  let fx = overlayFx([0.0, 0, 255])
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 1, 255, 0, 0, 128,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 0, g: 0, b: 255, a: 128)

test "color overlay blends with its mode":
  let fx = overlayFx([0.0, 0, 0], blend = "Mltp")
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 1, 255, 0, 0,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 0, g: 0, b: 0, a: 255)

test "first listed overlay paints on top":
  let fx = overlayMulti(@[overlayItem([255.0, 0, 0]),
    overlayItem([0.0, 0, 255])])
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 1, 1, 255, 255, 255,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)

test "disabled overlay paints nothing":
  let fx = overlayFx([0.0, 0, 255], enabled = false)
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 1, 255, 0, 0,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)

test "overlay master switch off paints nothing":
  let fx = overlayFx([0.0, 0, 255], master = false)
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 1, 255, 0, 0,
    extra = @[("lfx2", fx)])], 1, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)

# --- inner glow ---------------------------------------------------------------

proc innerGlowFx(size, spread, rng: float64, color: array[3, float64],
    opacity = 100.0, blend = "Nrml", center = false,
    precise = false, gradient = false, enabled = true,
    gstops: seq[tuple[pos: float64, r, g, b: float64]] = @[]): seq[byte] =
  var gl = newDescriptor("IrGl")
  discard gl.add("enab", boolValue(enabled))
  discard gl.add("Md  ", enumValue("BlnM", blend))
  discard gl.add("Opct", unitFloatValue("#Prc", opacity))
  discard gl.add("blur", doubleValue(size))
  discard gl.add("Ckmt", doubleValue(spread * 100.0))
  discard gl.add("Inpr", doubleValue(rng * 100.0))
  if center:
    discard gl.add("glwS", enumValue("glwS", "SrcC"))
  if precise:
    discard gl.add("GlwT", enumValue("GlwT", "PrBL"))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard gl.add("Clr ", descriptorValue(clr))
  if gradient:
    discard gl.add("Grad", descriptorValue(gradDesc(gstops)))
  var top = newDescriptor("null")
  discard top.add("IrGl", descriptorValue(gl))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "inner glow burns inward from the edge":
  let fx = innerGlowFx(2, 0, 0.5, [255.0, 0, 0])
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 4, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  let img = renderDocument(doc)
  check img.getPixel(2, 2) == Rgba(r: 255, g: 135, b: 135, a: 255)
  check img.getPixel(2, 1) == Rgba(r: 255, g: 84, b: 84, a: 255)
  check img.getPixel(1, 1) == Rgba(r: 255, g: 48, b: 48, a: 255)
  check img.getPixel(0, 0).a == 0

test "inner glow center source burns outward":
  let fx = innerGlowFx(2, 0, 0.5, [255.0, 0, 0], center = true)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 4, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  let img = renderDocument(doc)
  check img.getPixel(2, 2) == Rgba(r: 255, g: 120, b: 120, a: 255)
  check img.getPixel(2, 1) == Rgba(r: 255, g: 171, b: 171, a: 255)

test "inner glow size one uses the narrow falloff":
  let fx = innerGlowFx(1, 0, 0.5, [255.0, 0, 0])
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 4, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  let img = renderDocument(doc)
  check img.getPixel(2, 2) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 1) == Rgba(r: 255, g: 127, b: 127, a: 255)

test "inner glow precise paints the edge":
  # Size-2 precise red glow on white: the edge pixel takes the falloff.
  let fx = innerGlowFx(2, 0, 0.5, [255.0, 0, 0], precise = true)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 4, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  check renderDocument(doc).getPixel(2, 1) ==
    Rgba(r: 255, g: 85, b: 85, a: 255)

test "inner gradient glow paints the edge":
  let fx = innerGlowFx(2, 0, 0.5, [255.0, 0, 0], gradient = true)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 4, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  check renderDocument(doc).getPixel(2, 1) ==
    Rgba(r: 84, g: 84, b: 84, a: 255)

test "inner gradient glow follows the edge inward":
  let bw = @[(0.0, 0.0, 0.0, 0.0), (1.0, 255.0, 255.0, 255.0)]
  let fx = innerGlowFx(2, 0, 0.5, [255.0, 0, 0], gradient = true,
    gstops = bw)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 6, 6, 255, 255, 255,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(1, 3) == Rgba(r: 128, g: 128, b: 128, a: 255)
  check img.getPixel(2, 3) == Rgba(r: 239, g: 239, b: 239, a: 255)
  check img.getPixel(3, 3) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "precise inner gradient glow ramps linearly":
  let bw = @[(0.0, 0.0, 0.0, 0.0), (1.0, 255.0, 255.0, 255.0)]
  let fx = innerGlowFx(3, 0, 0.5, [255.0, 0, 0], precise = true,
    gradient = true, gstops = bw)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 8, 255, 255, 255,
    extra = @[("lfx2", fx)])], 9, 9)
  let img = renderDocument(doc)
  check img.getPixel(1, 4) == Rgba(r: 64, g: 64, b: 64, a: 255)
  check img.getPixel(2, 4) == Rgba(r: 128, g: 128, b: 128, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "disabled inner glow paints nothing":
  let fx = innerGlowFx(2, 0, 0.5, [255.0, 0, 0], enabled = false)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 4, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  check renderDocument(doc).getPixel(2, 1) ==
    Rgba(r: 255, g: 255, b: 255, a: 255)

# --- inner shadow ---------------------------------------------------------------

proc innerShadowFx(angle, dist, size, spread: float64,
    color: array[3, float64], opacity = 100.0, blend = "Nrml",
    enabled = true): seq[byte] =
  var sh = newDescriptor("IrSh")
  discard sh.add("enab", boolValue(enabled))
  discard sh.add("Md  ", enumValue("BlnM", blend))
  discard sh.add("Opct", unitFloatValue("#Prc", opacity))
  discard sh.add("lagl", doubleValue(angle))
  discard sh.add("Dstn", doubleValue(dist))
  discard sh.add("blur", doubleValue(size))
  discard sh.add("Ckmt", doubleValue(spread * 100.0))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard sh.add("Clr ", descriptorValue(clr))
  discard sh.add("useGlobalAngle", boolValue(false))
  var top = newDescriptor("null")
  discard top.add("IrSh", descriptorValue(sh))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "inner shadow size one darkens the edge pixel":
  # Photoshop oracle: size 1 darkens the first pixel inside every edge to
  # G 96 on orange, leaving the next pixel at 128. Wide layer so the
  # probed edge is straight.
  let fx = innerShadowFx(0, 0, 1, 0, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("org", 1, 1, 4, 9, 255, 128, 0,
    extra = @[("lfx2", fx)])], 9, 5)
  let img = renderDocument(doc)
  check img.getPixel(4, 1) == Rgba(r: 191, g: 96, b: 0, a: 255)
  check img.getPixel(4, 2) == Rgba(r: 255, g: 128, b: 0, a: 255)
  check img.getPixel(1, 1) == Rgba(r: 143, g: 72, b: 0, a: 255)

test "inner shadow size three ramps inward":
  # Measured: 85, 114, 128 going in from a straight edge. The layer sits
  # clear of the canvas edge so the blur reach reads real shape, not the
  # canvas boundary.
  let fx = innerShadowFx(0, 0, 3, 0, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("org", 3, 1, 9, 12, 255, 128, 0,
    extra = @[("lfx2", fx)])], 15, 11)
  let img = renderDocument(doc)
  check img.getPixel(6, 3) == Rgba(r: 170, g: 86, b: 0, a: 255)
  check img.getPixel(6, 4) == Rgba(r: 227, g: 114, b: 0, a: 255)
  check img.getPixel(6, 5) == Rgba(r: 255, g: 128, b: 0, a: 255)

test "inner shadow distance pushes a hard band":
  # Size 0 keeps the hard band: distance 2 darkens two rows, then clean.
  let fx = innerShadowFx(90, 2, 0, 0, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 11)
  let img = renderDocument(doc)
  check img.getPixel(2, 1) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 3) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(1, 4) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(3, 4) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 7) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "disabled inner shadow paints nothing":
  let fx = innerShadowFx(0, 0, 1, 0, [0.0, 0, 0], enabled = false)
  let doc = docOfFx(@[pxLayer("org", 1, 1, 6, 4, 255, 128, 0,
    extra = @[("lfx2", fx)])], 7, 5)
  check renderDocument(doc).getPixel(3, 1) ==
    Rgba(r: 255, g: 128, b: 0, a: 255)

# --- stroke ---------------------------------------------------------------------

proc strokeFx(size: float64, pos, blend: string, color: array[3, float64],
    opacity = 100.0, gradient = false, pattern = false,
    enabled = true, angle = 90.0,
    gstops: seq[tuple[pos: float64, r, g, b: float64]] = @[],
    patName = "", patId = "", patScale = 1.0): seq[byte] =
  var fr = newDescriptor("FrFX")
  discard fr.add("enab", boolValue(enabled))
  discard fr.add("Md  ", enumValue("BlnM", blend))
  discard fr.add("Opct", unitFloatValue("#Prc", opacity))
  discard fr.add("Sz  ", doubleValue(size))
  discard fr.add("Styl", enumValue("Styl", pos))
  if gradient:
    discard fr.add("PntT", enumValue("FrFl", "GrFl"))
    discard fr.add("Grad", descriptorValue(gradDesc(gstops)))
    discard fr.add("Angl", unitFloatValue("#Ang", angle))
  elif pattern:
    discard fr.add("PntT", enumValue("FrFl", "Ptrn"))
    var ptrn = newDescriptor("Ptrn")
    discard ptrn.add("Nm  ", textValue(patName))
    discard ptrn.add("Idnt", textValue(patId))
    discard fr.add("Ptrn", descriptorValue(ptrn))
    discard fr.add("Scl ", unitFloatValue("#Prc", patScale * 100.0))
  else:
    discard fr.add("PntT", enumValue("FrFl", "SClr"))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard fr.add("Clr ", descriptorValue(clr))
  var top = newDescriptor("null")
  discard top.add("FrFX", descriptorValue(fr))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "outside stroke rings the shape":
  let fx = strokeFx(2, "Outs", "Nrml", [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(3, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 1) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(5, 5) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(0, 0).a == 0
  check img.getPixel(6, 3).a == 0

test "inside stroke fills inward from the edge":
  let fx = strokeFx(2, "InsF", "Nrml", [255.0, 0, 0])
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 8, 255, 255, 255,
    extra = @[("lfx2", fx)])], 9, 9)
  let img = renderDocument(doc)
  check img.getPixel(4, 1) == Rgba(r: 255, g: 0, b: 0, a: 255)
  check img.getPixel(4, 2) == Rgba(r: 255, g: 0, b: 0, a: 255)
  check img.getPixel(4, 3) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "center stroke straddles the edge":
  let fx = strokeFx(2, "CtrF", "Nrml", [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(3, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 1).a == 0

test "disabled stroke paints nothing":
  var fr = newDescriptor("FrFX")
  discard fr.add("enab", boolValue(false))
  var top = newDescriptor("null")
  discard top.add("FrFX", descriptorValue(fr))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  let fx = spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))
  let doc = docOfFx(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  check renderDocument(doc).getPixel(1, 1).a == 0

# --- gradient overlay --------------------------------------------------------

proc gradientFx(style: string, angle, scale: float64,
    stops: seq[tuple[pos: float64, r, g, b: float64]],
    ostop: seq[tuple[pos: float64, op: float64]] = @[],
    reverse = false, opacity = 100.0, blend = "Nrml",
    enabled = true): seq[byte] =
  var grad = newDescriptor("Grdn")
  var clrs: seq[Value] = @[]
  for s in stops:
    var stop = newDescriptor("Clrt")
    var clr = newDescriptor("RGBC")
    discard clr.add("Rd  ", doubleValue(s.r))
    discard clr.add("Grn ", doubleValue(s.g))
    discard clr.add("Bl  ", doubleValue(s.b))
    discard stop.add("Clr ", descriptorValue(clr))
    discard stop.add("Lctn", intValue(int32(s.pos * 4096.0)))
    clrs.add(descriptorValue(stop))
  if clrs.len > 0:
    discard grad.add("Clrt", listValue(clrs))
  var ops: seq[Value] = @[]
  for o in ostop:
    var stop = newDescriptor("TrnS")
    discard stop.add("Opct", unitFloatValue("#Prc", o.op * 100.0))
    discard stop.add("Lctn", intValue(int32(o.pos * 4096.0)))
    ops.add(descriptorValue(stop))
  if ops.len > 0:
    discard grad.add("TrnS", listValue(ops))
  var gr = newDescriptor("GrFl")
  discard gr.add("enab", boolValue(enabled))
  discard gr.add("Md  ", enumValue("BlnM", blend))
  discard gr.add("Opct", unitFloatValue("#Prc", opacity))
  if style.len > 0:
    discard gr.add("Type", enumValue("GrdT", style))
  discard gr.add("Angl", unitFloatValue("#Ang", angle))
  discard gr.add("Scl ", unitFloatValue("#Prc", scale * 100.0))
  if reverse:
    discard gr.add("Rvrs", boolValue(true))
  discard gr.add("Grad", descriptorValue(grad))
  var top = newDescriptor("null")
  discard top.add("GrFl", descriptorValue(gr))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "linear gradient overlay spans the layer":
  # Black to white at angle 0 over a 5x1 layer: t hits 0, .2, .4, .6, .8.
  let fx = gradientFx("", 0, 1, @[(0.0, 0.0, 0.0, 0.0),
    (1.0, 255.0, 255.0, 255.0)])
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 1, 5, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 51, g: 51, b: 51, a: 255)
  check img.getPixel(2, 0) == Rgba(r: 102, g: 102, b: 102, a: 255)
  check img.getPixel(3, 0) == Rgba(r: 153, g: 153, b: 153, a: 255)
  check img.getPixel(4, 0) == Rgba(r: 204, g: 204, b: 204, a: 255)

test "reversed gradient overlay mirrors":
  let fx = gradientFx("", 0, 1, @[(0.0, 0.0, 0.0, 0.0),
    (1.0, 255.0, 255.0, 255.0)], reverse = true)
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 1, 5, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(4, 0) == Rgba(r: 51, g: 51, b: 51, a: 255)

test "radial gradient overlay centers on the layer":
  let fx = gradientFx("Rdl ", 90, 1, @[(0.0, 0.0, 0.0, 0.0),
    (1.0, 255.0, 255.0, 255.0)])
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 5, 5, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 5)
  let img = renderDocument(doc)
  check img.getPixel(2, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(0, 2) == Rgba(r: 204, g: 204, b: 204, a: 255)
  check img.getPixel(1, 2) == Rgba(r: 102, g: 102, b: 102, a: 255)

test "opacity stops fade the gradient":
  let fx = gradientFx("", 0, 1, @[(0.0, 0.0, 0.0, 0.0),
    (1.0, 255.0, 255.0, 255.0)], @[(0.0, 1.0), (1.0, 0.0)])
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 1, 5, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 92, g: 92, b: 92, a: 255)
  check img.getPixel(4, 0) == Rgba(r: 245, g: 245, b: 245, a: 255)

test "disabled gradient overlay paints nothing":
  let fx = gradientFx("", 0, 1, @[(0.0, 0.0, 0.0, 0.0),
    (1.0, 255.0, 255.0, 255.0)], enabled = false)
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 1, 5, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 255, b: 255, a: 255)

# --- satin ---------------------------------------------------------------------

proc satinFx(angle, dist, size: float64, color: array[3, float64],
    opacity = 100.0, blend = "Nrml", invert = false,
    enabled = true): seq[byte] =
  var ch = newDescriptor("ChFX")
  discard ch.add("enab", boolValue(enabled))
  discard ch.add("Md  ", enumValue("BlnM", blend))
  discard ch.add("Opct", unitFloatValue("#Prc", opacity))
  discard ch.add("lagl", doubleValue(angle))
  discard ch.add("Dstn", doubleValue(dist))
  discard ch.add("blur", doubleValue(size))
  if invert:
    discard ch.add("Invr", boolValue(true))
  var clr = newDescriptor("RGBC")
  discard clr.add("Rd  ", doubleValue(color[0]))
  discard clr.add("Grn ", doubleValue(color[1]))
  discard clr.add("Bl  ", doubleValue(color[2]))
  discard ch.add("Clr ", descriptorValue(clr))
  var top = newDescriptor("null")
  discard top.add("ChFX", descriptorValue(ch))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "satin distance pushes hard bands":
  # Angle 90, distance 2, size 0: two black rows top and bottom, clean middle.
  let fx = satinFx(90, 2, 0, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 9)
  let img = renderDocument(doc)
  check img.getPixel(2, 1) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 3) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 4) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 5) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 6) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 7) == Rgba(r: 0, g: 0, b: 0, a: 255)

test "satin size one softens the bands":
  let fx = satinFx(90, 2, 1, [0.0, 0, 0])
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 9)
  let img = renderDocument(doc)
  check img.getPixel(2, 1) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 2) == Rgba(r: 64, g: 64, b: 64, a: 255)
  check img.getPixel(2, 3) == Rgba(r: 191, g: 191, b: 191, a: 255)
  check img.getPixel(2, 4) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "inverted satin complements the plain one":
  let fx = satinFx(90, 2, 0, [0.0, 0, 0], invert = true)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 9)
  let img = renderDocument(doc)
  check img.getPixel(2, 1) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(2, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 4) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(2, 6) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "disabled satin paints nothing":
  let fx = satinFx(90, 2, 0, [0.0, 0, 0], enabled = false)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 4, 255, 255, 255,
    extra = @[("lfx2", fx)])], 5, 9)
  check renderDocument(doc).getPixel(2, 1) ==
    Rgba(r: 255, g: 255, b: 255, a: 255)

# --- pattern overlay --------------------------------------------------------

proc patternFx(name, id: string, scale = 1.0, angle = 0.0, link = true,
    phaseX = 0.0, phaseY = 0.0, opacity = 100.0, blend = "Nrml",
    enabled = true): seq[byte] =
  var pf = newDescriptor("patternFill")
  discard pf.add("enab", boolValue(enabled))
  discard pf.add("Md  ", enumValue("BlnM", blend))
  discard pf.add("Opct", unitFloatValue("#Prc", opacity))
  var ptrn = newDescriptor("Ptrn")
  discard ptrn.add("Nm  ", textValue(name))
  discard ptrn.add("Idnt", textValue(id))
  discard pf.add("Ptrn", descriptorValue(ptrn))
  discard pf.add("Scl ", unitFloatValue("#Prc", scale * 100.0))
  if angle != 0.0:
    discard pf.add("Angl", unitFloatValue("#Ang", angle))
  discard pf.add("Algn", boolValue(link))
  var ph = newDescriptor("Pnt ")
  discard ph.add("Hrzn", doubleValue(phaseX))
  discard ph.add("Vrtc", doubleValue(phaseY))
  discard pf.add("phase", descriptorValue(ph))
  var top = newDescriptor("null")
  discard top.add("patternFill", descriptorValue(pf))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

proc rbTile(): PsdPattern =
  ## 2x1 RGB tile: red, blue.
  PsdPattern(mode: 3, width: 2, height: 1, name: "rb", id: "rb-id",
    palette: none(string), depth: 8,
    channels: @[cast[string](@[byte 255, byte 0]),
      cast[string](@[byte 0, byte 0]),
      cast[string](@[byte 0, byte 255])],
    alpha: none(string))

proc docWithPattern(specs: seq[TestLayerSpec], w, h: int): Document =
  var doc = docOfFx(specs, w, h)
  doc.file.globalBlocks.add(newTaggedBlock("Patt",
    writePatternBlock([rbTile()])))
  doc

proc fxrpBytes(x, y: float64): seq[byte] =
  result = @[]
  putF64BE(result, x)
  putF64BE(result, y)

test "pattern overlay tiles red then blue":
  let fx = patternFx("rb", "rb-id")
  let doc = docWithPattern(@[pxLayer("wht", 0, 0, 1, 2, 255, 255, 255,
    extra = @[("lfx2", fx)])], 2, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 255, g: 0, b: 0, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)

test "linked overlay follows the layer":
  let fx = patternFx("rb", "rb-id")
  let doc = docWithPattern(@[pxLayer("wht", 0, 1, 1, 3, 255, 255, 255,
    extra = @[("lfx2", fx)])], 4, 1)
  let img = renderDocument(doc)
  check img.getPixel(1, 0) == Rgba(r: 255, g: 0, b: 0, a: 255)
  check img.getPixel(2, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)

test "unlinked overlay anchors at the origin":
  let fx = patternFx("rb", "rb-id", link = false)
  let doc = docWithPattern(@[pxLayer("wht", 0, 1, 1, 3, 255, 255, 255,
    extra = @[("lfx2", fx)])], 4, 1)
  let img = renderDocument(doc)
  check img.getPixel(1, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(2, 0) == Rgba(r: 255, g: 0, b: 0, a: 255)

test "reference point anchors linked tiling":
  let fx = patternFx("rb", "rb-id")
  let doc = docWithPattern(@[pxLayer("wht", 0, 1, 1, 3, 255, 255, 255,
    extra = @[("lfx2", fx), ("fxrp", fxrpBytes(2.0, 0.0))])], 4, 1)
  check effectsReferencePoint(doc.layers()[0]).get() == (x: 2.0, y: 0.0)
  let img = renderDocument(doc)
  check img.getPixel(1, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(2, 0) == Rgba(r: 255, g: 0, b: 0, a: 255)

test "half scale averages the tile":
  let fx = patternFx("rb", "rb-id", scale = 0.5)
  let doc = docWithPattern(@[pxLayer("wht", 0, 0, 1, 2, 255, 255, 255,
    extra = @[("lfx2", fx)])], 2, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 128, g: 0, b: 128, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 128, g: 0, b: 128, a: 255)

test "rotation turns the tile":
  let fx = patternFx("rb", "rb-id", angle = 90.0)
  let doc = docWithPattern(@[pxLayer("wht", 0, 0, 2, 1, 255, 255, 255,
    extra = @[("lfx2", fx)])], 1, 2)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(0, 1) == Rgba(r: 255, g: 0, b: 0, a: 255)

test "phase shifts the tiling":
  let fx = patternFx("rb", "rb-id", phaseX = 1.0)
  let doc = docWithPattern(@[pxLayer("wht", 0, 0, 1, 2, 255, 255, 255,
    extra = @[("lfx2", fx)])], 2, 1)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 255, g: 0, b: 0, a: 255)

test "missing pattern paints nothing":
  let fx = patternFx("nope", "nope-id")
  let doc = docOfFx(@[pxLayer("wht", 0, 0, 1, 2, 255, 255, 255,
    extra = @[("lfx2", fx)])], 2, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 255, b: 255, a: 255)

test "disabled pattern overlay paints nothing":
  let fx = patternFx("rb", "rb-id", enabled = false)
  let doc = docWithPattern(@[pxLayer("wht", 0, 0, 1, 2, 255, 255, 255,
    extra = @[("lfx2", fx)])], 2, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 255, b: 255, a: 255)

# --- bevel ---------------------------------------------------------------------

proc bevelFx(angle, altitude, size, depthPct: float64, up = true,
    style = "", technique = "", hiOp = 100.0, shOp = 100.0,
    enabled = true): seq[byte] =
  var eb = newDescriptor("ebbl")
  discard eb.add("enab", boolValue(enabled))
  if style.len > 0:
    discard eb.add("bvlS", enumValue("bvlS", style))
  if technique.len > 0:
    discard eb.add("bvlT", enumValue("bvlT", technique))
  discard eb.add("srgR", unitFloatValue("#Prc", depthPct * 100.0))
  if not up:
    discard eb.add("bvlD", enumValue("bvlD", "Out "))
  discard eb.add("blur", doubleValue(size))
  discard eb.add("lagl", doubleValue(angle))
  discard eb.add("Lald", doubleValue(altitude))
  discard eb.add("hglM", enumValue("BlnM", "Scrn"))
  discard eb.add("hglO", unitFloatValue("#Prc", hiOp))
  discard eb.add("sdwM", enumValue("BlnM", "Mltp"))
  discard eb.add("sdwO", unitFloatValue("#Prc", shOp))
  var top = newDescriptor("null")
  discard top.add("ebbl", descriptorValue(eb))
  var w = initWriter()
  w.putU32(0)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

test "smooth inner bevel lights the top and shadows the bottom":
  let fx = bevelFx(90, 30, 3, 1)
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  let img = renderDocument(doc)
  check img.getPixel(4, 2) == Rgba(r: 228, g: 228, b: 228, a: 255)
  check img.getPixel(4, 3) == Rgba(r: 128, g: 128, b: 128, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(1, 2) == Rgba(r: 184, g: 184, b: 184, a: 255)
  check img.getPixel(4, 0).a == 0

test "down bevel flips the shading":
  let fx = bevelFx(90, 30, 3, 1, up = false)
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  let img = renderDocument(doc)
  check img.getPixel(4, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 228, g: 228, b: 228, a: 255)

test "default opacity shades softly":
  let fx = bevelFx(90, 30, 3, 1, hiOp = 75, shOp = 75)
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  let img = renderDocument(doc)
  check img.getPixel(4, 2) == Rgba(r: 203, g: 203, b: 203, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 20, g: 20, b: 20, a: 255)

test "chisel hard facets the edge":
  # Constant-slope ramps: flat highlight and shadow bands, planar middle.
  let fx = bevelFx(90, 30, 3, 1, technique = "PrBL")
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  let img = renderDocument(doc)
  check img.getPixel(4, 2) == Rgba(r: 197, g: 197, b: 197, a: 255)
  check img.getPixel(4, 3) == Rgba(r: 128, g: 128, b: 128, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 43, g: 43, b: 43, a: 255)
  check img.getPixel(1, 2) == Rgba(r: 163, g: 163, b: 163, a: 255)

test "chisel soft steepens the edge pixel":
  let fx = bevelFx(90, 30, 3, 1, technique = "Slmt")
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  let img = renderDocument(doc)
  check img.getPixel(4, 2) == Rgba(r: 219, g: 219, b: 219, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 4, g: 4, b: 4, a: 255)

test "chisel emboss shades its inside":
  let fx = bevelFx(90, 30, 5, 1, style = "Embs", technique = "PrBL")
  let doc = docOfFx(@[pxLayer("gry", 3, 2, 8, 11, 128, 128, 128,
    extra = @[("lfx2", fx)])], 13, 11)
  let img = renderDocument(doc)
  check img.getPixel(6, 3) == Rgba(r: 202, g: 202, b: 202, a: 255)
  check img.getPixel(6, 7) == Rgba(r: 34, g: 34, b: 34, a: 255)

test "distance fields measure a single pixel":
  let (din, dout) = bevelDistsNim(@[0.0, 0.0, 0.0, 0.0, 1.0, 0.0,
    0.0, 0.0, 0.0], 3, 3, 2.0)
  check din[4] == 0.5
  check abs(dout[0] - 0.91421356) < 1e-4
  check dout[4] == -0.5
  check din[0] == -0.5

test "chisel height ramps by the book":
  check bevelChiselHNim(0, 5.0, 2.5, -0.5, false) == 0.5
  check bevelChiselHNim(0, 5.0, -0.5, 1.0, false) == 0.0
  check bevelChiselHNim(1, 5.0, -0.5, 0.0, false) == 7.0 / 6.0

test "outer bevel shades the backdrop":
  let fx = bevelFx(90, 30, 3, 1, style = "OtrB")
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 9, 11, 64, 64, 64),
    pxLayer("gry", 3, 2, 6, 9, 128, 128, 128,
      extra = @[("lfx2", fx)])], 11, 9)
  let img = renderDocument(doc)
  check img.getPixel(5, 2) == Rgba(r: 231, g: 231, b: 231, a: 255)
  check img.getPixel(5, 6) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(5, 3) == Rgba(r: 128, g: 128, b: 128, a: 255)
  check img.getPixel(5, 0) == Rgba(r: 64, g: 64, b: 64, a: 255)

test "emboss shades both sides of the edge":
  let fx = bevelFx(90, 30, 3, 1, style = "Embs")
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 9, 11, 64, 64, 64),
    pxLayer("gry", 3, 2, 6, 9, 128, 128, 128,
      extra = @[("lfx2", fx)])], 11, 9)
  let img = renderDocument(doc)
  check img.getPixel(5, 3) == Rgba(r: 219, g: 219, b: 219, a: 255)
  check img.getPixel(5, 5) == Rgba(r: 4, g: 4, b: 4, a: 255)
  check img.getPixel(5, 2) == Rgba(r: 210, g: 210, b: 210, a: 255)
  check img.getPixel(5, 6) == Rgba(r: 0, g: 0, b: 0, a: 255)

test "pillow emboss faces its outside the other way":
  let fx = bevelFx(90, 30, 3, 1, style = "PlEb")
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 9, 11, 64, 64, 64),
    pxLayer("gry", 3, 2, 6, 9, 128, 128, 128,
      extra = @[("lfx2", fx)])], 11, 9)
  let img = renderDocument(doc)
  check img.getPixel(5, 3) == Rgba(r: 219, g: 219, b: 219, a: 255)
  check img.getPixel(5, 2) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(5, 6) == Rgba(r: 210, g: 210, b: 210, a: 255)

test "stroke emboss shades like an inner bevel":
  let fx = bevelFx(90, 30, 3, 1, style = "strokeEmboss")
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  check renderDocument(doc).getPixel(4, 2) ==
    Rgba(r: 228, g: 228, b: 228, a: 255)

test "disabled bevel paints nothing":
  let fx = bevelFx(90, 30, 3, 1, enabled = false)
  let doc = docOfFx(@[pxLayer("gry", 2, 1, 5, 8, 128, 128, 128,
    extra = @[("lfx2", fx)])], 9, 7)
  check renderDocument(doc).getPixel(4, 2) ==
    Rgba(r: 128, g: 128, b: 128, a: 255)

# --- precise glows ---------------------------------------------------------------

test "precise outer glow falls linearly off the edge":
  let fx = glowFx(3, 0, 0.5, [0.0, 0, 0], precise = true)
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 11, 11, 255, 255, 255),
    pxLayer("wht", 4, 4, 7, 7, 255, 255, 255,
      extra = @[("lfx2", fx)])], 11, 11)
  let img = renderDocument(doc)
  check img.getPixel(3, 5) == Rgba(r: 64, g: 64, b: 64, a: 255)
  check img.getPixel(2, 5) == Rgba(r: 127, g: 127, b: 127, a: 255)
  check img.getPixel(1, 5) == Rgba(r: 191, g: 191, b: 191, a: 255)
  check img.getPixel(5, 5) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "precise outer glow holds the spread solid":
  let fx = glowFx(5, 0.4, 0.5, [0.0, 0, 0], precise = true)
  let doc = docOfFx(@[
    pxLayer("bg", 0, 0, 13, 13, 255, 255, 255),
    pxLayer("wht", 5, 5, 8, 8, 255, 255, 255,
      extra = @[("lfx2", fx)])], 13, 13)
  let img = renderDocument(doc)
  check img.getPixel(1, 6) == Rgba(r: 127, g: 127, b: 127, a: 255)
  check img.getPixel(3, 6) == Rgba(r: 0, g: 0, b: 0, a: 255)

test "precise inner glow ramps inward":
  let fx = innerGlowFx(3, 0, 0.5, [0.0, 0, 0], precise = true)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 8, 255, 255, 255,
    extra = @[("lfx2", fx)])], 9, 9)
  let img = renderDocument(doc)
  check img.getPixel(1, 4) == Rgba(r: 64, g: 64, b: 64, a: 255)
  check img.getPixel(2, 4) == Rgba(r: 127, g: 127, b: 127, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 255, g: 255, b: 255, a: 255)

test "precise inner glow center source inverts":
  let fx = innerGlowFx(3, 0, 0.5, [0.0, 0, 0], center = true, precise = true)
  let doc = docOfFx(@[pxLayer("wht", 1, 1, 8, 8, 255, 255, 255,
    extra = @[("lfx2", fx)])], 9, 9)
  let img = renderDocument(doc)
  check img.getPixel(1, 4) == Rgba(r: 191, g: 191, b: 191, a: 255)
  check img.getPixel(4, 4) == Rgba(r: 0, g: 0, b: 0, a: 255)

# --- gradient and pattern strokes -------------------------------------------------

test "gradient stroke runs black to white":
  let bw = @[(0.0, 0.0, 0.0, 0.0), (1.0, 255.0, 255.0, 255.0)]
  let fx = strokeFx(2, "Outs", "Nrml", [0.0, 0, 0], gradient = true,
    angle = 0.0, gstops = bw)
  let doc = docOfFx(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(1, 3) == Rgba(r: 0, g: 0, b: 0, a: 255)
  check img.getPixel(4, 3) == Rgba(r: 170, g: 170, b: 170, a: 255)
  check img.getPixel(5, 3) == Rgba(r: 255, g: 255, b: 255, a: 255)
  check img.getPixel(0, 3).a == 0

test "pattern stroke tiles red blue red":
  let fx = strokeFx(2, "Outs", "Nrml", [0.0, 0, 0], pattern = true,
    patName = "rb", patId = "rb-id")
  let doc = docWithPattern(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  let img = renderDocument(doc)
  check img.getPixel(1, 3) == Rgba(r: 255, g: 0, b: 0, a: 255)
  check img.getPixel(2, 3) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(4, 3) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(5, 3) == Rgba(r: 255, g: 0, b: 0, a: 255)

test "missing pattern stroke paints nothing":
  let fx = strokeFx(2, "Outs", "Nrml", [0.0, 0, 0], pattern = true,
    patName = "nope", patId = "nope-id")
  let doc = docWithPattern(@[pxLayer("blk", 3, 3, 4, 4, 0, 0, 0,
    extra = @[("lfx2", fx)])], 7, 7)
  check renderDocument(doc).getPixel(1, 3).a == 0

# --- smart filter mask -----------------------------------------------------------

proc soldPayload(placed: string, filters: seq[Descriptor],
    maskEnable = true): seq[byte] =
  var inner = newDescriptor("filterFXStyle")
  discard inner.add("enab", boolValue(true))
  discard inner.add("filterMaskEnable", boolValue(maskEnable))
  var items: seq[Value] = @[]
  for f in filters: items.add(descriptorValue(f))
  discard inner.add("filterFXList", listValue(items))
  var top = newDescriptor("null")
  discard top.add("Idnt", textValue("uuid-9"))
  discard top.add("placed", textValue(placed))
  discard top.add("filterFX", descriptorValue(inner))
  var w = initWriter()
  w.putStr4("soLD")
  w.putU32(4)
  w.putU32(16)
  w.writeDescriptorBody(top)
  let s = w.toString()
  spanBytes(Span(src: newStringSource(s), start: 0, stop: s.len))

proc smartFilterItem(name, cls: string): Descriptor =
  var d = newDescriptor("filterFX")
  discard d.add("Nm  ", textValue(name))
  discard d.add("enab", boolValue(true))
  var bo = newDescriptor("null")
  discard bo.add("Md  ", enumValue("BlnM", "Nrml"))
  discard bo.add("Opct", unitFloatValue("#Prc", 100.0))
  discard d.add("blendOptions", descriptorValue(bo))
  var fl = newDescriptor(cls)
  discard fl.add("Rds ", doubleValue(3.0))
  discard d.add("Fltr", descriptorValue(fl))
  d

proc feidChannel(comp: int, data: string): string =
  var w = initWriter()
  w.putU32(1)
  var body = initWriter()
  body.putU16(uint16(comp))
  body.put(data)
  let s = body.toString()
  w.putU64(uint64(s.len))
  w.put(s)
  w.toString()

proc feidAbsent(): string =
  var w = initWriter()
  w.putU32(0)
  w.toString()

proc feidPayload(uuid: string, top, left, bottom, right: int32,
    channels: seq[string], mask = "", maskRect = [0'i32, 0, 0, 0]): seq[byte] =
  var inner = initWriter()
  inner.putU8(uint8(uuid.len))
  inner.put(uuid)
  if ((1 + uuid.len) and 1) == 1: inner.putU8(0)
  inner.putU32(1)
  var body = initWriter()
  body.putI32(top)
  body.putI32(left)
  body.putI32(bottom)
  body.putI32(right)
  body.putU32(8)
  body.putU32(uint32(max(0, channels.len - 2)))
  for c in channels: body.put(c)
  let bs = body.toString()
  inner.putU64(uint64(bs.len))
  inner.put(bs)
  if mask.len > 0:
    inner.putU8(1)
    inner.putI32(maskRect[0])
    inner.putI32(maskRect[1])
    inner.putI32(maskRect[2])
    inner.putI32(maskRect[3])
    var mb = initWriter()
    mb.putU16(0)
    mb.put(mask)
    let ms = mb.toString()
    inner.putU64(uint64(ms.len))
    inner.put(ms)
  else:
    inner.putU8(0)
  let s = inner.toString()
  var w = initWriter()
  w.putU32(1)
  w.putU32(0)
  w.putU32(uint32(s.len))
  w.put(s)
  let r = w.toString()
  result = newSeq[byte](r.len)
  for i, c in r: result[i] = byte(c)

proc docWithFeid(specs: seq[TestLayerSpec], w, h: int,
    feid: seq[byte]): Document =
  var doc = docOfFx(specs, w, h)
  doc.file.globalBlocks.add(newTaggedBlock("FEid",
    cast[string](feid)))
  doc

test "filter mask mixes unfiltered back":
  # Stored red (as if filtered); unfiltered blue; mask hides the left pixel.
  let sold = soldPayload("p-1", @[smartFilterItem("Gaussian Blur...", "GsnB")])
  let feid = feidPayload("p-1", 0, 0, 1, 2,
    @[feidChannel(0, "\x00\x00"), feidChannel(0, "\x00\x00"),
      feidChannel(0, "\xFF\xFF")],
    mask = "\x00\xFF", maskRect = [0'i32, 0, 1, 2])
  let doc = docWithFeid(@[pxLayer("red", 0, 0, 1, 2, 255, 0, 0,
    extra = @[("SoLd", sold)])], 2, 1, feid)
  let img = renderDocument(doc)
  check img.getPixel(0, 0) == Rgba(r: 0, g: 0, b: 255, a: 255)
  check img.getPixel(1, 0) == Rgba(r: 255, g: 0, b: 0, a: 255)

test "all-white mask leaves pixels alone":
  let sold = soldPayload("p-1", @[smartFilterItem("Gaussian Blur...", "GsnB")])
  let feid = feidPayload("p-1", 0, 0, 1, 2,
    @[feidChannel(0, "\x00\x00"), feidChannel(0, "\x00\x00"),
      feidChannel(0, "\xFF\xFF")],
    mask = "\xFF\xFF", maskRect = [0'i32, 0, 1, 2])
  let doc = docWithFeid(@[pxLayer("red", 0, 0, 1, 2, 255, 0, 0,
    extra = @[("SoLd", sold)])], 2, 1, feid)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)

test "disabled mask leaves pixels alone":
  let sold = soldPayload("p-1", @[smartFilterItem("Gaussian Blur...", "GsnB")],
    maskEnable = false)
  let feid = feidPayload("p-1", 0, 0, 1, 2,
    @[feidChannel(0, "\x00\x00"), feidChannel(0, "\x00\x00"),
      feidChannel(0, "\xFF\xFF")],
    mask = "\x00\xFF", maskRect = [0'i32, 0, 1, 2])
  let doc = docWithFeid(@[pxLayer("red", 0, 0, 1, 2, 255, 0, 0,
    extra = @[("SoLd", sold)])], 2, 1, feid)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)

test "missing cache leaves pixels alone":
  let sold = soldPayload("p-9", @[smartFilterItem("Gaussian Blur...", "GsnB")])
  let doc = docOfFx(@[pxLayer("red", 0, 0, 1, 2, 255, 0, 0,
    extra = @[("SoLd", sold)])], 2, 1)
  check renderDocument(doc).getPixel(0, 0) ==
    Rgba(r: 255, g: 0, b: 0, a: 255)
