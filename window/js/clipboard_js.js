// The system clipboard for the w2d js window backend.
//
// Browsers only hand a page the clipboard's text in a paste event (the
// user pressed Ctrl/Cmd+V or chose Paste), so the text of the last one is
// kept here and get_clipboard_text returns it: a game that pastes on
// Ctrl/Cmd+V sees it the same frame, as the paste event comes with the
// key. Writing goes to navigator.clipboard (it needs a secure context:
// https or localhost) and is kept here too, so a copy then a paste inside
// the page works anywhere.

;(function () {
  let wasmMemory = null
  let text = ''

  window.setClipboardWasmMemory = function (memory) {
    wasmMemory = memory
  }

  window.addEventListener('paste', (e) => {
    const pasted = e.clipboardData && e.clipboardData.getData('text/plain')
    if (typeof pasted === 'string') text = pasted
  })

  const encoder = new TextEncoder()
  const decoder = new TextDecoder()

  window.clipboardJsImports = {
    w2d_clipboard: {
      // The kept text's length in UTF-8 bytes.
      _js_clipboard_length: () => encoder.encode(text).length,
      // Copy up to len bytes of the kept text to ptr; returns the count.
      _js_clipboard_read: (ptr, len) => {
        if (!wasmMemory) return 0
        const bytes = encoder.encode(text)
        const n = Math.min(len, bytes.length)
        new Uint8Array(wasmMemory.buffer, ptr, n).set(bytes.subarray(0, n))
        return n
      },
      _js_clipboard_write: (ptr, len) => {
        if (!wasmMemory) return
        text = decoder.decode(new Uint8Array(wasmMemory.buffer, ptr, len).slice())
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(text).catch(() => {})
        }
      },
    },
  }
})()
