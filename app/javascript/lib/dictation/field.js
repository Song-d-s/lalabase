// The two kinds of fields somebody dictates into, behind one question: write this at
// the caret (neo_dictation_controller). `write` is asked for the text once it is known
// what stands around the caret: write({ before, after }) -> text, "" writes nothing.
//
// * At the caret, always: a person may move it while they speak, and goes on there. A
//   selection is never replaced, the words follow it. A field nobody was in yet takes
//   them at its end.
// * Writing never moves the focus: on a phone that would push the keyboard over the
//   page with every word. #enter is for a caller who wants the caret in the field.

export function fieldFor(element) {
  return element.localName === "lexxy-editor" ? new RichField(element) : new PlainField(element)
}

// A textarea.
class PlainField {
  constructor(element) {
    this.element = element
    this.visited = document.activeElement === element
    element.addEventListener("focus", () => { this.visited = true }, { once: true })
  }

  enter() {
    const { element } = this
    if (!this.visited) element.setSelectionRange(element.value.length, element.value.length)
    element.focus()
  }

  insert(write) {
    const { element } = this
    const at = this.visited ? element.selectionEnd : element.value.length
    const text = write({ before: element.value.slice(0, at), after: element.value.slice(at) })
    if (text === "") return

    this.visited = true
    element.setSelectionRange(at, at)
    // As typed where the caret is in the field, so the browser's own undo knows it.
    if (document.activeElement === element && document.execCommand?.("insertText", false, text)) return

    element.setRangeText(text, at, at, "end")
    element.dispatchEvent(new Event("input", { bubbles: true }))
  }
}

// The rich text editor (Lexxy, which is Lexical inside). Its document is no text with
// one caret: the selection names a node and a place in it, and only inside an update
// of the editor may either be touched.
class RichField {
  constructor(element) {
    this.element = element
  }

  enter() {
    this.placeCaret()
    this.element.focus()
  }

  // An editor nobody was in yet has no selection.
  placeCaret() {
    const { editor, selection } = this.element
    if (!editor.getEditorState().read(() => selection.selectedNodeWithOffset().node)) selection.placeCursorAtTheEnd()
  }

  insert(write) {
    const { editor, selection } = this.element
    this.placeCaret()
    editor.update(() => {
      const { node, offset } = selection.selectedNodeWithOffset()
      if (!node) return

      const text = write(around(node, offset))
      if (text === "") return
      // A picture has no place in itself: behind it.
      const caret = node.select ? node.select(offset, offset) : node.selectNext()
      caret.insertText(text)
    }, this.options())
  }

  // Written at once, so a form that is sent next holds it. Without the focus the
  // browser's own selection stays where it is: putting it into the editor would take
  // the focus there.
  options() {
    return this.element.contains(document.activeElement) ? { discrete: true } : { discrete: true, tag: "skip-dom-selection" }
  }
}

// The text in front of a place of the document and behind it, as far as its own line
// goes; a line break counts as the space it is.
function around(node, offset) {
  if (typeof node.getChildAtIndex === "function") {
    return { before: node.getChildAtIndex(offset - 1)?.getTextContent() || "", after: node.getChildAtIndex(offset)?.getTextContent() || "" }
  }
  const text = node.getTextContent()
  return {
    before: text.slice(0, offset) || node.getPreviousSibling()?.getTextContent() || "",
    after: text.slice(offset) || node.getNextSibling()?.getTextContent() || ""
  }
}
