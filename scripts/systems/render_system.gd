# RenderSystem
# Purpose: Owns Cid's pixel-art presentation: a fixed Internal_Resolution held
# constant for the whole session, nearest-neighbor (point) texture filtering with
# no linear filtering on any pixel-art texture, and equal-scale upscaling of the
# internal image onto the Output_Display. The internal image is fit within the
# output preserving its aspect ratio, with the remaining area filled by exact
# black letterbox (top/bottom) or pillarbox (left/right) bars; when the output
# aspect ratio matches the internal aspect ratio the image covers the whole
# display with no bars. On desktop the layout is recomputed whenever the window
# is resized. The core layout math lives in the pure static
# compute_viewport_layout() so it can be property-tested without a scene tree.
# (Req 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7)
class_name RenderSystem
extends Node

## Supported fixed Internal_Resolution options (Req 3.1). Exactly one is held
## constant for the entire session.
const INTERNAL_RESOLUTION_320 := Vector2i(320, 180)
const INTERNAL_RESOLUTION_384 := Vector2i(384, 216)

## Emitted whenever the viewport layout is (re)computed, e.g. on startup and on
## every desktop window resize. Carries the layout dictionary produced by
## [method compute_viewport_layout].
signal layout_changed(layout: Dictionary)

## The Internal_Resolution chosen for this session. Set once in [method _ready]
## and never mutated afterwards so it is held constant for the entire session
## (Req 3.1). Defaults to 320x180.
@export var internal_resolution: Vector2i = INTERNAL_RESOLUTION_320

# The most recently computed layout (see compute_viewport_layout). Cached so
# other systems can query the current bars/content rect without recomputing.
var _current_layout: Dictionary = {}

# The Internal_Resolution locked for the session; copied from internal_resolution
# in _ready and treated as immutable thereafter.
var _locked_internal_resolution: Vector2i = INTERNAL_RESOLUTION_320


func _ready() -> void:
	# Lock the Internal_Resolution for the session (Req 3.1). After this point the
	# value never changes, regardless of later edits to internal_resolution.
	_locked_internal_resolution = internal_resolution

	# Enforce nearest-neighbor filtering with no linear filtering on pixel-art
	# textures (Req 3.3, 3.4). The project default is already point filtering;
	# setting it on the viewport guarantees it regardless of inherited state.
	var viewport := get_viewport()
	if viewport != null:
		viewport.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST

	# Recompute the layout whenever the window is resized on desktop (Req 3.7).
	var window := get_window()
	if window != null and not window.size_changed.is_connected(_on_window_size_changed):
		window.size_changed.connect(_on_window_size_changed)

	_recompute_layout()


## Returns the Internal_Resolution locked for this session (Req 3.1).
func get_internal_resolution() -> Vector2i:
	return _locked_internal_resolution


## Returns the most recently computed viewport layout (see
## [method compute_viewport_layout]).
func get_current_layout() -> Dictionary:
	return _current_layout


# Recompute the layout from the current output (window) size and cache/broadcast
# it. Used on startup and on every window resize.
func _recompute_layout() -> void:
	var output: Vector2i = _get_output_size()
	_current_layout = compute_viewport_layout(_locked_internal_resolution, output)
	layout_changed.emit(_current_layout)


func _on_window_size_changed() -> void:
	_recompute_layout()


# Resolve the current Output_Display size in pixels from the active window,
# falling back to the locked Internal_Resolution when no window is available.
func _get_output_size() -> Vector2i:
	var window := get_window()
	if window != null:
		return window.size
	return _locked_internal_resolution


## Compute the viewport upscale layout that fits [param internal] within
## [param output] while preserving the internal aspect ratio.
##
## Pure function with no node side effects so it can be exercised by property
## tests without a running scene tree. Returns a dictionary:
## [codeblock]
## {
##     "scale": float,            # equal horizontal AND vertical scale factor
##     "content_rect": Rect2i,    # upscaled image area, centered in the output
##     "bars": Array[Rect2i],     # black letterbox/pillarbox bars (empty if none)
## }
## [/codeblock]
##
## The scale is the largest factor that keeps the internal image fully inside the
## output (Req 3.2 — equal H/V scale). The content rectangle preserves the
## internal aspect ratio and fits entirely within the output. Where the output
## aspect ratio differs from the internal aspect ratio, the remaining area is
## filled exactly by black letterbox (top/bottom) or pillarbox (left/right) bars
## (Req 3.5); where the aspect ratios match, the content covers the whole output
## and no bars are produced (Req 3.6). The same computation re-runs on every
## window resize (Req 3.7).
static func compute_viewport_layout(internal: Vector2i, output: Vector2i) -> Dictionary:
	var bars: Array[Rect2i] = []

	# Guard against degenerate inputs (zero/negative dimensions): there is nothing
	# meaningful to scale, so report a zero scale, an empty content rect, and no
	# bars rather than dividing by zero.
	if internal.x <= 0 or internal.y <= 0 or output.x <= 0 or output.y <= 0:
		return {
			"scale": 0.0,
			"content_rect": Rect2i(0, 0, 0, 0),
			"bars": bars,
		}

	var scale_x := float(output.x) / float(internal.x)
	var scale_y := float(output.y) / float(internal.y)
	# Equal horizontal and vertical scale: take the smaller factor so the image
	# fits entirely within the output along both axes (Req 3.2).
	var scale: float = min(scale_x, scale_y)

	var content_w: int
	var content_h: int

	if scale_x < scale_y:
		# Width-limited: the image fills the output width exactly and is shorter
		# than the output, producing letterbox bars on the top and bottom.
		content_w = output.x
		content_h = int(round(float(internal.y) * scale))
	elif scale_y < scale_x:
		# Height-limited: the image fills the output height exactly and is
		# narrower than the output, producing pillarbox bars on left and right.
		content_h = output.y
		content_w = int(round(float(internal.x) * scale))
	else:
		# Aspect ratios match: cover the entire output with no bars (Req 3.6).
		content_w = output.x
		content_h = output.y

	# Never let rounding push the content beyond the output bounds.
	content_w = mini(content_w, output.x)
	content_h = mini(content_h, output.y)

	# Center the content within the output. Integer division means any odd-pixel
	# remainder is absorbed by the trailing bar so the bars exactly fill the
	# remaining area (Req 3.5).
	var offset_x := (output.x - content_w) / 2
	var offset_y := (output.y - content_h) / 2
	var content_rect := Rect2i(offset_x, offset_y, content_w, content_h)

	# Build the black bars filling the area not covered by the content rect.
	if content_h < output.y:
		# Letterbox: top and bottom bars span the full output width.
		var top_h := offset_y
		var bottom_y := offset_y + content_h
		var bottom_h := output.y - bottom_y
		if top_h > 0:
			bars.append(Rect2i(0, 0, output.x, top_h))
		if bottom_h > 0:
			bars.append(Rect2i(0, bottom_y, output.x, bottom_h))
	if content_w < output.x:
		# Pillarbox: left and right bars span the full output height.
		var left_w := offset_x
		var right_x := offset_x + content_w
		var right_w := output.x - right_x
		if left_w > 0:
			bars.append(Rect2i(0, 0, left_w, output.y))
		if right_w > 0:
			bars.append(Rect2i(right_x, 0, right_w, output.y))

	return {
		"scale": scale,
		"content_rect": content_rect,
		"bars": bars,
	}
