# Types (shared core definitions)
# Purpose: Central home for cross-system enums and small resource-loading helpers
# used throughout Cid. Defines the platform-agnostic input device enum and the
# press-classification enum consumed by the InputSystem, and provides a safe
# resource loader that loads exclusively via res:// paths, logs a descriptive
# error naming any path that fails to load, and returns null so callers can
# degrade gracefully without crashing (Req 19.8, 19.11).
class_name Types
extends RefCounted

## The input source the InputSystem is currently routing gameplay input from:
## touch on mobile, and either a gamepad or keyboard-and-mouse on desktop.
enum Device { TOUCH, GAMEPAD, KEYBOARD_MOUSE }

## Classification of a Grapple_Interact_Control press by hold duration, with the
## boundary defined at 200 ms: a TAP is shorter than 200 ms, a HOLD is 200 ms or
## longer.
enum PressKind { TAP, HOLD }


## Safely load a resource from a res:// path.
##
## Loads the resource at [param path] via Godot's resource loader. On failure
## (the path does not start with res://, the resource is missing, or it fails to
## load) an error is logged that names the offending path and the function
## returns null, allowing callers to degrade gracefully instead of crashing.
##
## [param path] must be a res:// resource path; absolute filesystem paths are
## rejected to keep the project free of absolute paths (Req 19.8).
static func safe_load(path: String) -> Resource:
	if not path.begins_with("res://"):
		push_error("safe_load: refusing to load non-res:// path: '%s'" % path)
		return null

	if not ResourceLoader.exists(path):
		push_error("safe_load: resource not found at path: '%s'" % path)
		return null

	var resource: Resource = ResourceLoader.load(path)
	if resource == null:
		push_error("safe_load: failed to load resource at path: '%s'" % path)
		return null

	return resource
