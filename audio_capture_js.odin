#+build js
package engine

// No filesystem on web.
@(private = "package")
write_file :: proc(path: string, data: []u8) -> bool {
	return false
}
