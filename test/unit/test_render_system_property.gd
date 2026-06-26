# Property test for the RenderSystem viewport layout (spec task 3.2).
# Exercises RenderSystem.compute_viewport_layout across many randomly generated
# Output_Display sizes against both supported fixed Internal_Resolutions, checking
# the equal-scale, aspect-preserving, fits-within-output, and exact-bar-fill
# invariants that define Property 4. Built on the QuickCheck-style PropertyTest
# harness (min 100 cases per property).
extends PropertyTest

# The two supported fixed Internal_Resolution options (Req 3.1).
const INTERNAL_OPTIONS := [Vector2i(320, 180), Vector2i(384, 216)]

# Pixel tolerance absorbing integer rounding of the upscaled content dimensions.
const ROUND_TOL := 1.0


# Feature: cid-mobile-platformer, Property 4: Viewport layout integrity
#
# For any Output_Display size and fixed Internal_Resolution,
# compute_viewport_layout produces equal horizontal and vertical scale factors, a
# content rectangle whose aspect ratio equals the internal aspect ratio and that
# fits entirely within the output, with letterbox/pillarbox bars exactly filling
# the remaining area (no bars when the aspect ratios match). This holds for any
# window size, including after a resize.
#
# Validates: Requirements 3.2, 3.5, 3.6, 3.7
func test_viewport_layout_integrity():
	for_all(
		[
			Gen.one_of(INTERNAL_OPTIONS),
			Gen.int_range(64, 4096),
			Gen.int_range(64, 4096),
		],
		func(internal: Vector2i, out_w: int, out_h: int) -> bool:
			var output := Vector2i(out_w, out_h)
			var layout := RenderSystem.compute_viewport_layout(internal, output)
			return _layout_is_valid(internal, output, layout)
	)


# Feature: cid-mobile-platformer, Property 4 (matching-aspect clause):
# When the Output_Display aspect ratio matches the Internal_Resolution aspect
# ratio (here forced by using an exact integer multiple of the internal size),
# the content covers the entire output and no bars are produced (Req 3.6).
func test_viewport_layout_no_bars_on_matching_aspect():
	for_all(
		[
			Gen.one_of(INTERNAL_OPTIONS),
			Gen.int_range(1, 16),
		],
		func(internal: Vector2i, mult: int) -> bool:
			var output := Vector2i(internal.x * mult, internal.y * mult)
			var layout := RenderSystem.compute_viewport_layout(internal, output)
			var bars: Array = layout["bars"]
			var content: Rect2i = layout["content_rect"]
			# Matching aspect: no bars, content fills the whole output, and the
			# scale equals the integer multiple exactly.
			return (
				bars.is_empty()
				and content == Rect2i(0, 0, output.x, output.y)
				and is_equal_approx(float(layout["scale"]), float(mult))
			)
	)


# Validates every Property-4 invariant for a single (internal, output) case.
func _layout_is_valid(internal: Vector2i, output: Vector2i, layout: Dictionary) -> bool:
	var scale: float = layout["scale"]
	var content: Rect2i = layout["content_rect"]
	var bars: Array = layout["bars"]

	# Equal horizontal AND vertical scale: the single returned scale factor, when
	# applied to both internal axes, reproduces the content dimensions (within
	# integer rounding). This is what "equal H/V scale factors" means (Req 3.2).
	if absf(float(content.size.x) - float(internal.x) * scale) > ROUND_TOL:
		return false
	if absf(float(content.size.y) - float(internal.y) * scale) > ROUND_TOL:
		return false

	# Content aspect ratio equals the internal aspect ratio (within rounding):
	# content_h should match internal.y scaled from content_w (Req 3.5, 3.6).
	var expected_h := float(internal.y) * float(content.size.x) / float(internal.x)
	if absf(float(content.size.y) - expected_h) > ROUND_TOL:
		return false

	# Content fits entirely within the output (Req 3.5, 3.6).
	if content.position.x < 0 or content.position.y < 0:
		return false
	if content.position.x + content.size.x > output.x:
		return false
	if content.position.y + content.size.y > output.y:
		return false

	# Bars exactly fill the remaining area: content area plus the sum of bar
	# areas equals the full output area, with no bar overlapping the content and
	# every bar inside the output (Req 3.5).
	var content_area := content.size.x * content.size.y
	var bars_area := 0
	var output_rect := Rect2i(0, 0, output.x, output.y)
	for bar in bars:
		var b: Rect2i = bar
		# Each bar must have a positive area and lie within the output bounds.
		if b.size.x <= 0 or b.size.y <= 0:
			return false
		if not output_rect.encloses(b):
			return false
		# A bar must never cover any part of the content rectangle.
		if b.intersects(content):
			return false
		bars_area += b.size.x * b.size.y
	if content_area + bars_area != output.x * output.y:
		return false

	# No bars when the content already covers the whole output (matching aspect),
	# and conversely bars must be present whenever the content is smaller than the
	# output (Req 3.6).
	var covers_output := content.size.x == output.x and content.size.y == output.y
	if covers_output and not bars.is_empty():
		return false
	if not covers_output and bars.is_empty():
		return false

	return true
