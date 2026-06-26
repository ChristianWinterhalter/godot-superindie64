# MenuModel (pure menu-selection helpers)
# Purpose: The selection model shared by Cid's Main_Menu, Pause_Menu, Settings,
# and the controller-disconnected prompt (Req 13, 17). A menu is modelled as an
# ordered list of selectable option ids plus a focus index; this script provides
# the PURE focus-navigation and confirm-resolution logic decoupled from any Control
# node, so the menu controllers stay thin (scene composition + signal wiring) and
# the menu-flow example tests (task 16.3) can drive the selection logic without a
# running scene tree.
#
# Conventions: every function here is a side-effect-free static function operating
# only on its arguments. NO_FOCUS models "no option is targeted"; resolving a
# Confirm against it yields the empty string so a Confirm that targets neither a
# valid option does nothing (Req 13.8).
class_name MenuModel
extends RefCounted

## Sentinel focus index meaning "no option is currently focused/targeted". A
## Confirm resolved against this index activates nothing (Req 13.8).
const NO_FOCUS: int = -1


## Pure: wrap [param index] into the valid range [0, count) for a menu of
## [param count] options. Indices past the end wrap to the front and indices
## before the start wrap to the back, giving cyclic navigation. Returns
## [constant NO_FOCUS] when the menu has no options ([param count] <= 0).
static func wrap_focus(index: int, count: int) -> int:
	if count <= 0:
		return NO_FOCUS
	return ((index % count) + count) % count


## Pure: move the focus from [param index] by [param delta] steps through a menu of
## [param count] options, wrapping cyclically at both ends (Req 13, 17.1). A
## [constant NO_FOCUS] starting index is treated as just before the first option so
## a downward move lands on the first option and an upward move on the last.
## Returns [constant NO_FOCUS] when the menu has no options.
static func move_focus(index: int, delta: int, count: int) -> int:
	if count <= 0:
		return NO_FOCUS
	var start: int = index
	if start == NO_FOCUS:
		start = -1 if delta >= 0 else 0
	return wrap_focus(start + delta, count)


## Pure: resolve the option id activated by a Confirm against [param option_ids]
## when [param index] is focused. Returns the focused option id for an in-range
## index and the empty string for [constant NO_FOCUS] or any out-of-range index, so
## a Confirm that targets no valid option resolves to "do nothing" (Req 13.8).
static func resolve_confirm(option_ids: PackedStringArray, index: int) -> String:
	if index < 0 or index >= option_ids.size():
		return ""
	return option_ids[index]


## Pure: whether [param index] is a focusable option in a menu of [param count]
## options. Convenience used by controllers to decide whether to draw a highlight.
static func has_focus(index: int, count: int) -> bool:
	return index >= 0 and index < count
