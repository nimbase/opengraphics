## Smart-filter stacks: typed read-only views over `filterFX`.
##
## Layout via `references/photocraft` (`smart_map`, `blocks.parse_smart`):
## `SoLd`/`SoLE` descriptor holds `filterFX` (class `filterFXStyle`) with
## `enab`, mask flags and `filterFXList` (application order, first = bottom).
## Each item carries `Nm` (menu text), `blendOptions` (`Opct` UntF #Prc,
## `Md` enum BlnM), `enab`, optional `Fltr` (dialog params, class = filter
## class e.g. `GsnB`) and `filterID` (4-char code or numeric).
##
## `FEid`/`FXid` global blocks cache the smart filter's unfiltered pixels
## and mask, keyed by the placed object's id. Envelope, channel slots and
## mask all parse to typed views; only unknown compressions stay opaque.
## Nothing here rewrites a file; it only reads.

import std/options

import ./compression
import ./descriptor
import ./error
import ./header
import ./io
import ./layers
import ./tagged

type
  SmartFilter* = object
    raw*: Descriptor
    name*: string ## localized menu text (`Nm`)
    filterClass*: string ## `Fltr` class, e.g. "GsnB"; "" when absent
    filterId*: int32
    hasFilterId*: bool
    command*: string ## mapped command, or "psd.unsupportedFilter"
    blend*: string ## `blendOptions.Md` value, e.g. "Nrml"; "" when absent
    opacity*: float32 ## 0..1
    visible*: bool

  FilterStack* = object
    enabled*: bool
    maskEnabled*: bool
    maskLinked*: bool
    filters*: seq[SmartFilter]

const
  UnsupportedFilter* = "psd.unsupportedFilter"
  FilterCommands*: array[54, tuple[class, command: string]] = [
    ("GsnB", "filter.blur.gaussianBlur"),
    ("boxblur", "filter.blur.boxBlur"),
    ("MtnB", "filter.blur.motionBlur"),
    ("surfaceBlur", "filter.blur.surfaceBlur"),
    ("SmrB", "filter.blur.smartBlur"),
    ("RdlB", "filter.blur.radialBlur"),
    ("UnsM", "filter.sharpen.unsharpMask"),
    ("AdNs", "filter.noise.addNoise"),
    ("Mdn ", "filter.noise.median"),
    ("HghP", "filter.other.highPass"),
    ("Mxm ", "filter.other.maximum"),
    ("Mnm ", "filter.other.minimum"),
    ("Ofst", "filter.other.offset"),
    ("Cstm", "filter.other.custom"),
    ("Msc ", "filter.pixelate.mosaic"),
    ("Mztn", "filter.pixelate.mezzotint"),
    ("ClrH", "filter.pixelate.colorHalftone"),
    ("Embs", "filter.stylize.emboss"),
    ("Dfs ", "filter.stylize.diffuse"),
    ("TrcC", "filter.stylize.traceContour"),
    ("Crst", "filter.pixelate.crystallize"),
    ("Pntl", "filter.pixelate.pointillize"),
    ("Wnd ", "filter.stylize.wind"),
    ("Extr", "filter.stylize.extrude"),
    ("Tls ", "filter.stylize.tiles"),
    ("Lvls", "image.adjustments.levels"),
    ("Crvs", "image.adjustments.curves"),
    ("adaptCorrect", "image.adjustments.shadowsHighlights"),
    ("Blr ", "filter.blur.blur"),
    ("BlrM", "filter.blur.blurMore"),
    ("Avrg", "filter.blur.average"),
    ("Dspc", "filter.noise.despeckle"),
    ("FndE", "filter.stylize.findEdges"),
    ("Fct ", "filter.pixelate.facet"),
    ("Frgm", "filter.pixelate.fragment"),
    ("Shrp", "filter.sharpen.sharpen"),
    ("ShrM", "filter.sharpen.sharpenMore"),
    ("ShrE", "filter.sharpen.sharpenEdges"),
    ("Slrz", "filter.stylize.solarize"),
    ("smartSharpen", "filter.sharpen.smartSharpen"),
    ("DstS", "filter.noise.dustAndScratches"),
    ("Pnch", "filter.distort.pinch"),
    ("Plr ", "filter.distort.polarCoordinates"),
    ("Rple", "filter.distort.ripple"),
    ("Sphr", "filter.distort.spherize"),
    ("Twrl", "filter.distort.twirl"),
    ("Wave", "filter.distort.wave"),
    ("ZgZg", "filter.distort.zigZag"),
    ("Invr", "image.adjustments.invert"),
    ("LnsF", "filter.render.lensFlare"),
    ("GEfc", "psd.unsupportedFilter"),
    ("cameraRaw", "psd.unsupportedFilter"),
    ("Displace", "psd.unsupportedFilter"),
    ("HStr", "psd.unsupportedFilter"),
  ]

proc commandFor*(filterClass: string): string =
  for (c, cmd) in FilterCommands:
    if c == filterClass: return cmd
  UnsupportedFilter

proc parseSmartFilter*(d: Descriptor): SmartFilter =
  result.raw = d
  result.name = d.getText("Nm  ")
  result.visible = d.getBool("enab", true)
  let fl = d.getDescriptor("Fltr")
  if fl.isSome:
    result.filterClass = fl.get().classId.asString()
    result.command = commandFor(result.filterClass)
  else:
    result.command = commandFor("")
  if result.command == UnsupportedFilter and result.filterClass.len == 0:
    # No-options filters (Blur, Sharpen...) carry only filterID; keep the
    # numeric id as the identity and stay unsupported without a class.
    result.command = UnsupportedFilter
  let fid = d.get("filterID")
  if fid.isSome and fid.get().kind == vInteger:
    result.filterId = fid.get().integer
    result.hasFilterId = true
  let bo = d.getDescriptor("blendOptions")
  if bo.isSome:
    let b = bo.get()
    let md = b.get("Md  ")
    if md.isSome and md.get().kind == vEnumerated:
      result.blend = md.get().valueId.asString()
    let op = b.get("Opct")
    if op.isSome:
      case op.get().kind
      of vUnitFloat: result.opacity = float32(op.get().floatUnitValue / 100.0)
      of vDouble: result.opacity = float32(op.get().double / 100.0)
      of vInteger: result.opacity = float32(op.get().integer) / 100.0f32
      else: result.opacity = 1.0f32
    else:
      result.opacity = 1.0f32
  else:
    result.opacity = 1.0f32
    result.blend = "Nrml"

proc parseFilterStack*(d: Descriptor): Option[FilterStack] =
  let fx = d.getDescriptor("filterFX")
  if fx.isNone: return none(FilterStack)
  let f = fx.get()
  result = some(FilterStack(
    enabled: f.getBool("enab", true),
    maskEnabled: f.getBool("filterMaskEnable", true),
    maskLinked: f.getBool("filterMaskLinked", false)))
  let lst = f.get("filterFXList")
  if lst.isSome and lst.get().kind == vList:
    for it in lst.get().items:
      if it.kind == vDescriptor:
        result.get().filters.add(parseSmartFilter(it.descriptor))
      elif it.kind == vGlobalObject:
        result.get().filters.add(parseSmartFilter(it.globalObject))

proc filtersOfLayer*(layer: LayerRecord): Option[FilterStack] =
  ## The layer's smart-filter stack, from `SoLd`/`SoLE`'s descriptor.
  ## `none` when absent or unreadable; `PlLd` layers predate filters.
  ## Trailing bytes after the descriptor are tolerated: the block carries
  ## more than the descriptor.
  for key in ["SoLd", "SoLE"]:
    let b = layer.getBlock(key)
    if b.isNone: continue
    if b.get().data.len < 8: continue
    try:
      let vd = parseBlockDescriptor(b.get().data, PlacedBlockPrefixLen)
      let st = parseFilterStack(vd.descriptor)
      if st.isSome: return st
    except PsdError:
      continue
  none(FilterStack)

proc hasSmartFilters*(layer: LayerRecord): bool {.inline.} =
  filtersOfLayer(layer).isSome and filtersOfLayer(layer).get().filters.len > 0

type
  FilterChannel* = object
    ## One plane slot of an `FEid`/`FXid` item: `maxChannels + 2` follow the
    ## depth. Absent slots stay `written == false`; present ones carry a
    ## u16 compression word (0 raw, 1 PackBits RLE) and the plane bytes.
    written*: bool
    compression*: int
    data*: Span

  FilterCacheMask* = object
    ## The item's filter mask (`extra`): grayscale plane over `rect`.
    rect*: Rect
    compression*: int
    data*: Span

  FilterCacheItem* = object
    ## One `FEid`/`FXid` global block: the cached filter source for the
    ## placed object `placedId`, over `rect` at `depth` bits. Colour planes
    ## run from slot 0, transparency (when present) rides in a later slot,
    ## and `mask` shows where the filters apply.
    placedId*: string
    rect*: Rect
    depth*: int
    maxChannels*: int
    channels*: seq[FilterChannel]
    mask*: Option[FilterCacheMask]
    raw*: Span

const
  MaxFilterChannels* = 64
    ## Cap on an item's channel slots, mirroring the pattern bound: corrupt
    ## counts cannot force a large allocation.

proc parseCacheBody(f: var Reader): tuple[maxch: int,
    channels: seq[FilterChannel], mask: Option[FilterCacheMask]] =
  ## Channel slots and mask of a cache item, read leniently: any truncation
  ## yields the slots decoded so far (possibly none) rather than failing the
  ## item, whose envelope already validated.
  result = (0, @[], none(FilterCacheMask))
  try:
    if f.remaining < 4: return
    let maxch = int(f.readU32BE())
    if maxch < 0 or maxch > MaxFilterChannels: return
    result.maxch = maxch
    for _ in 0 ..< maxch + 2:
      if f.remaining < 4: return
      if f.readU32BE() == 0:
        result.channels.add(FilterChannel(written: false, compression: 0,
          data: toSpan("")))
        continue
      if f.remaining < 8: return
      let ln = int64(f.readU64BE())
      if ln < 2 or ln > f.remaining: return
      var body = f.sub(ln)
      let comp = int(body.readU16BE())
      result.channels.add(FilterChannel(written: true, compression: comp,
        data: body.peekRest()))
    if f.remaining < 1: return
    if f.readU8() == 0: return
    if f.remaining < 16: return
    let mtop = f.readI32BE()
    let mleft = f.readI32BE()
    let mbottom = f.readI32BE()
    let mright = f.readI32BE()
    if mtop >= mbottom or mleft >= mright: return
    if f.remaining < 8: return
    let mln = int64(f.readU64BE())
    if mln < 2 or mln > f.remaining: return
    var mbody = f.sub(mln)
    let mcomp = int(mbody.readU16BE())
    result.mask = some(FilterCacheMask(
      rect: Rect(top: mtop, left: mleft, bottom: mbottom, right: mright),
      compression: mcomp, data: mbody.peekRest()))
  except PsdError:
    discard

proc parseFilterCache*(data: Span): Option[FilterCacheItem] =
  ## Envelope of one `FEid`/`FXid` item: a length prefix trio, the placed id
  ## as a length-byte string, three opaque words, the item rect and the bit
  ## depth. The string padding is not fixed across writers, so both
  ## alignments are tried and the one with a sane rect wins; anything else
  ## returns `none` and the caller keeps the block raw.
  if data.len < 16: return none(FilterCacheItem)
  var r = initReader(data)
  try:
    discard r.readU32BE() # version-ish
    discard r.readU32BE() # flags-ish, zero in the wild
    let rest = int(r.readU32BE())
    if rest + 12 != data.len: return none(FilterCacheItem)
    if r.remaining() < 1: return none(FilterCacheItem)
    let n = int(r.readU8())
    if n < 1 or n > 128: return none(FilterCacheItem)
    let idAbs = r.pos
    if data.len < (idAbs - data.start) + n + 12 + 16 + 4:
      return none(FilterCacheItem)
    var idBytes = newString(n)
    for k in 0 ..< n:
      let b = ord(data.byteAt((idAbs - data.start) + k))
      if b < 0x20 or b > 0x7E: return none(FilterCacheItem)
      idBytes[k] = char(b)
    for pad in [0, 1]:
      let baseRel = (idAbs - data.start) + n + pad
      if data.len < baseRel + 12 + 16 + 4: continue
      var f = initReader(data.slice(baseRel, data.len))
      discard f.readU32BE() # item version, then the body length
      discard f.readU64BE()
      let top = f.readI32BE()
      let left = f.readI32BE()
      let bottom = f.readI32BE()
      let right = f.readI32BE()
      let depth = int(f.readU32BE())
      if top >= bottom or left >= right: continue
      if abs(int64(bottom) - int64(top)) > 300000 or
          abs(int64(right) - int64(left)) > 300000:
        continue
      if depth notin [1, 8, 16, 32]: continue
      let body = parseCacheBody(f)
      return some(FilterCacheItem(placedId: idBytes,
        rect: Rect(top: top, left: left, bottom: bottom, right: right),
        depth: depth, maxChannels: body.maxch, channels: body.channels,
        mask: body.mask, raw: data))
    none(FilterCacheItem)
  except PsdError:
    none(FilterCacheItem)

proc filterCacheItems*(blocks: openArray[TaggedBlock]): seq[FilterCacheItem] =
  ## Every parseable `FEid`/`FXid` cache item; unreadable blocks stay raw in
  ## the file and are skipped here rather than raising.
  for b in blocks:
    if b.key == "FEid" or b.key == "FXid":
      let it = parseFilterCache(b.data)
      if it.isSome: result.add(it.get())

proc placedFilterCache*(blocks: openArray[TaggedBlock],
    placedId: string): Option[FilterCacheItem] =
  ## The cache item for one placed object id, or `none`.
  for it in filterCacheItems(blocks):
    if it.placedId == placedId: return some(it)
  none(FilterCacheItem)

proc filterChannelPlane*(ch: FilterChannel, w, h, depth: int,
    limits = defaultLimits()): Option[string] =
  ## Decoded plane bytes (`w * h` samples, big-endian) or `none` when the
  ## slot is absent, truncated or compressed unknown. Raw copies out; RLE
  ## channels carry a u32 row-count table (PSB width even in PSD) ahead of
  ## the PackBits rows. Depths 1/8/16/32 only.
  if not ch.written or w <= 0 or h <= 0: return none(string)
  if depth notin [1, 8, 16, 32]: return none(string)
  try:
    case ch.compression
    of 0:
      let bpp = if depth == 1: 0 else: depth div 8
      let need =
        if depth == 1: ((w + 7) div 8) * h
        else: w * h * bpp
      limits.checkDecoded(int64(need), "filter cache plane")
      if ch.data.len < need: return none(string)
      some(ch.data.head(need).clone)
    of 1:
      let layout = PlaneLayout(planes: 1, width: w, height: h,
        depth: depth, version: Version.Psb)
      some(decodePlanes(Rle, ch.data, layout, limits))
    else: none(string)
  except PsdError:
    none(string)
proc placedIdOfLayer*(layer: LayerRecord): Option[string] =
  ## The smart object's instance id (`placed` text in `SoLd`/`SoLE`),
  ## which keys its `FEid`/`FXid` filter cache. `none` when absent.
  ## Trailing bytes after the descriptor are tolerated, as in
  ## `filtersOfLayer`.
  for key in ["SoLd", "SoLE"]:
    let b = layer.getBlock(key)
    if b.isNone: continue
    if b.get().data.len < 8: continue
    try:
      let vd = parseBlockDescriptor(b.get().data, PlacedBlockPrefixLen)
      let p = vd.descriptor.getText("placed")
      if p.len > 0: return some(p)
    except PsdError:
      continue
  none(string)

proc filterSourcePixels*(item: FilterCacheItem):
    Option[tuple[w, h: int, px: seq[array[4, uint8]]]] =
  ## Unfiltered placed pixels at 8-bit RGBA over the item rect: colour
  ## from slots 0..2 (slot 0 alone reads as gray), alpha from the last
  ## written slot past the colour ones, opaque without one. Other depths
  ## and channel counts stay undecoded.
  if item.depth != 8: return none(tuple[w, h: int, px: seq[array[4, uint8]]])
  let w = int(item.rect.right - item.rect.left)
  let h = int(item.rect.bottom - item.rect.top)
  if w <= 0 or h <= 0: return none(tuple[w, h: int, px: seq[array[4, uint8]]])
  var planes: seq[string] = @[]
  for i in 0 ..< 3:
    if i < item.channels.len and item.channels[i].written:
      let pl = filterChannelPlane(item.channels[i], w, h, 8)
      if pl.isNone: return none(tuple[w, h: int, px: seq[array[4, uint8]]])
      planes.add(pl.get())
  if planes.len notin [1, 3]: return none(tuple[w, h: int, px: seq[array[4, uint8]]])
  var alpha = newString(w * h)
  for i in 0 ..< w * h: alpha[i] = '\xFF'
  let ai = item.channels.high
  if ai >= planes.len and ai < item.channels.len and
      item.channels[ai].written:
    let ap = filterChannelPlane(item.channels[ai], w, h, 8)
    if ap.isNone: return none(tuple[w, h: int, px: seq[array[4, uint8]]])
    alpha = ap.get()
  var px = newSeq[array[4, uint8]](w * h)
  for i in 0 ..< w * h:
    let g0 = uint8(ord(planes[0][i]))
    if planes.len == 1:
      px[i] = [g0, g0, g0, uint8(ord(alpha[i]))]
    else:
      px[i] = [g0, uint8(ord(planes[1][i])), uint8(ord(planes[2][i])),
        uint8(ord(alpha[i]))]
  some((w: w, h: h, px: px))

proc filterMaskPixels*(item: FilterCacheItem):
    Option[tuple[rect: Rect, w, h: int, px: seq[uint8]]] =
  ## The item's filter mask as 8-bit coverage over its own rect. `none`
  ## without a mask or outside 8-bit.
  if item.mask.isNone or item.depth != 8:
    return none(tuple[rect: Rect, w, h: int, px: seq[uint8]])
  let m = item.mask.get()
  let w = int(m.rect.right - m.rect.left)
  let h = int(m.rect.bottom - m.rect.top)
  if w <= 0 or h <= 0: return none(tuple[rect: Rect, w, h: int, px: seq[uint8]])
  let ch = FilterChannel(written: true, compression: m.compression,
    data: m.data)
  let pl = filterChannelPlane(ch, w, h, 8)
  if pl.isNone: return none(tuple[rect: Rect, w, h: int, px: seq[uint8]])
  var px = newSeq[uint8](w * h)
  for i in 0 ..< w * h: px[i] = uint8(ord(pl.get()[i]))
  some((rect: m.rect, w: w, h: h, px: px))

