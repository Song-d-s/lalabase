// What: how spoken words join the text of a field (lib/dictation/text.js).
// Type: node:test, pure functions.
// Why:  "HalloWelt" and "Hallo  Welt" are what a person has to repair by hand after
//   every single dictation into a field that was not empty.
import { test } from "node:test"
import assert from "node:assert/strict"
import { gapNeeded, joined } from "../../../../app/javascript/lib/dictation/text.js"

const write = (before, pieces) => pieces.reduce((text, words, index) => text + joined(words, { before: text, first: index === 0 }), before)

test("joins the words of one dictation as they come", () => {
  assert.equal(write("", ["Guten", " Morgen", ",", " Ada", "."]), "Guten Morgen, Ada.")
  assert.equal(write("", [" Guten", " Mor", "gen"]), "Guten Morgen")
})

test("puts one space between what stood there and the first word", () => {
  assert.equal(write("Hallo", ["Welt"]), "Hallo Welt")
  assert.equal(write("Hallo", [" Welt"]), "Hallo Welt")
  assert.equal(write("Hallo ", [" Welt"]), "Hallo Welt")
  assert.equal(write("Hallo.\n", [" Und", " weiter"]), "Hallo.\nUnd weiter")
  assert.equal(write("Er sagte \"Ja\"", ["Dann"]), "Er sagte \"Ja\" Dann")
})

test("puts none behind an opening bracket, quotation mark or hyphen, and none before a full stop", () => {
  assert.equal(write("Hallo (", ["Welt"]), "Hallo (Welt")
  assert.equal(write("Er sagte \"", ["Ja"]), "Er sagte \"Ja")
  assert.equal(write("Er sagte „", ["Ja"]), "Er sagte „Ja")
  assert.equal(write("E-", ["Mail"]), "E-Mail")
  assert.equal(write("Hallo", [".", " Und"]), "Hallo. Und")
})

test("never tears a word of the service apart when the caret stands behind a letter", () => {
  assert.equal(joined("gen", { before: "Mor", first: false }), "gen")
})

test("writes a line break of the service as a space", () => {
  assert.equal(write("", ["Eins", "\n\nzwei"]), "Eins zwei")
})

test("asks for a space where the last word would grow into the next one", () => {
  assert.equal(gapNeeded({ before: "Guten", after: "Morgen" }), true)
  assert.equal(gapNeeded({ before: "Guten", after: " Morgen" }), false)
  assert.equal(gapNeeded({ before: "Guten ", after: "Morgen" }), false)
  assert.equal(gapNeeded({ before: "Guten", after: "." }), false)
  assert.equal(gapNeeded({ before: "Guten", after: "" }), false)
  assert.equal(gapNeeded({ before: "", after: "Morgen" }), false)
})
