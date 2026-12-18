// How spoken words join the text that is already in a field. Pure
// (spec/javascript/lib/dictation/text.test.js).
//
// The service sends each piece with the space in front that belongs there ("Good",
// " morning"), and the first one without, because it knows nothing of the field.

// After these no space follows: a bracket, a dash, and a quotation mark that has none
// in front of it (behind a word it is the closing one).
const OPENS = /(^|\s)["'“‘«»‹›]$|[([{<„‚¿¡/\-–—]$/u
const WORD = /[\p{L}\p{N}]/u

// What to write for `words` at a caret with the text `before` it (its last characters
// are enough, "" at the start of a line or a block).
//   first  nothing of this dictation is in the field yet
export function joined(words, { before, first }) {
  const text = words.replace(/\s+/gu, " ")
  if (before === "" || /\s$/u.test(before)) return text.trimStart()
  if (!first || text.startsWith(" ") || OPENS.test(before)) return text
  // A comma or a full stop follows the word it belongs to.
  return WORD.test(text.charAt(0)) ? ` ${text}` : text
}

// Spoken into the middle of a sentence, the last word must not grow together with the
// one that stood there.
export function gapNeeded({ before, after }) {
  return /\S$/u.test(before) && !OPENS.test(before) && WORD.test(after.charAt(0))
}
