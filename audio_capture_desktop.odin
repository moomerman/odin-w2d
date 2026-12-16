#+build !js
package engine

import "core:os"

@(private = "package")
write_file :: proc(path: string, data: []u8) -> bool {
	return os.write_entire_file(path, data) == nil
}
