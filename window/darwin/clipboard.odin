#+build darwin
// The system clipboard's text, through NSPasteboard.

package window_darwin

import "base:runtime"
import "core:strings"
import Foundation "core:sys/darwin/Foundation"
import NS "vendor:darwin/AppKit"

// NSPasteboardTypeString.
@(private = "file")
TEXT_TYPE :: "public.utf8-plain-text"

@(private)
native_get_clipboard :: proc(allocator: runtime.Allocator) -> string {
	pb := NS.Pasteboard.generalPasteboard()
	if pb == nil {return ""}
	text := pb->stringForType(Foundation.AT(TEXT_TYPE))
	if text == nil {return ""}
	return strings.clone_from_cstring(text->UTF8String(), allocator)
}

@(private)
native_set_clipboard :: proc(text: string) {
	pb := NS.Pasteboard.generalPasteboard()
	if pb == nil {return}
	pb->clearContents()
	s := Foundation.String.alloc()->initWithBytes(
		raw_data(text),
		Foundation.UInteger(len(text)),
		Foundation.UTF8StringEncoding,
	)
	defer s->release()
	pb->setString(s, Foundation.AT(TEXT_TYPE))
}
