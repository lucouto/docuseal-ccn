import assert from 'node:assert/strict'
import test from 'node:test'
import { likelyPassportMrz, readLikelyPassportMrz, validTd3 } from '../../app/javascript/submission_form/ccn_passport_mrz.js'

const first = 'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<'
const second = 'L898902C36UTO7408122F1204159ZE184226B<<<<<10'
const expected = {
  documentNumber: 'L898902C3',
  nationality: 'UTO',
  birthDate: '740812',
  sex: 'F',
  expiryDate: '120415',
  surname: 'ERIKSSON',
  givenNames: 'ANNA MARIA'
}

test('validates the ICAO TD3 specimen and parses its fields', () => {
  assert.deepEqual(validTd3([first, second]), { valid: true, fields: expected, errors: [] })
})

test('rejects a wrong document number, birth date, expiry or composite check digit', () => {
  for (const [index, field] of [[9, 'documentNumber'], [19, 'birthDate'], [27, 'expiryDate'], [43, 'composite']]) {
    const corrupted = second.slice(0, index) + '7' + second.slice(index + 1)
    const result = validTd3([first, corrupted])

    assert.equal(result.valid, false)
    assert.ok(result.errors.includes(field))
  }
})

test('repairs OCR confusions only in positional digit and letter fields', () => {
  const firstOcr = first.replace('ERIKSSON', 'ER1K550N').replace(/</g, '‹')
  const secondOcr = 'L898902C3GUT074OBLZZFIZQ4IS9ZE184226B<<<<<LQ'

  assert.deepEqual(validTd3([firstOcr, secondOcr]), { valid: true, fields: expected, errors: [] })
  assert.equal(validTd3([first, second.replace('L898902', 'L8989O2')]).valid, false)
})

test('finds the MRZ among other OCR lines', () => {
  assert.deepEqual(validTd3(`PASSPORT\r\n${first}\r\n\r\n${second}\r\n123456`),
    { valid: true, fields: expected, errors: [] })
})

test('rejects garbage, cropped lines, and TD1 identity card text', () => {
  const td1 = 'I<UTOD231458907<<<<<<<<<<<<<<<\n7408122F1204159UTO<<<<<<<<<<<6\nERIKSSON<<ANNA<MARIA<<<<<<<<<<'

  for (const input of ['garbage', '<'.repeat(44) + '\n' + '<'.repeat(44), [first.slice(1), second], td1]) {
    assert.deepEqual(validTd3(input), { valid: false, fields: null, errors: ['format'] })
  }
})

test('recognizes a likely passport with any one corrupted check digit', () => {
  assert.equal(likelyPassportMrz([first, second]), true)

  for (const index of [9, 19, 27, 43]) {
    const corrupted = second.slice(0, index) + '7' + second.slice(index + 1)

    assert.equal(likelyPassportMrz([first, corrupted]), true)
  }
})

test('recognizes a likely passport despite a noisy name line and unreadable composite digit', () => {
  const corrupted = second.slice(0, -1) + '?'

  assert.equal(likelyPassportMrz(`PKUTOERIKSS?N<<ANNA\n${corrupted}`), true)
  assert.equal(likelyPassportMrz(`P«UTOERIKSS?N\n${corrupted}`), true)
})

test('requires a passport prefix and two field checks for a likely passport', () => {
  const corrupted = `${second.slice(0, 9)}7${second.slice(10, 19)}7${second.slice(20)}`

  assert.equal(likelyPassportMrz([first, corrupted]), false)
  assert.equal(likelyPassportMrz(['I<UTOERIKSSON', second]), false)
  assert.equal(likelyPassportMrz(second), false)
})

test('does not recognize TD1 identity cards, random OCR text, or a book page as likely passports', () => {
  const td1 = 'I<UTOD231458907<<<<<<<<<<<<<<<\n7408122F1204159UTO<<<<<<<<<<<6\nERIKSSON<<ANNA<MARIA<<<<<<<<<<'
  const random = 'P<XYZABC\nABC123FGH4ABC1234567M1234567ABCDEFGHIJKLMN89'
  const page = 'Preface\nPeople had travelled here from distant places.\nPage 3'

  for (const input of [td1, random, page]) assert.equal(likelyPassportMrz(input), false)
})

test('recognizes a likely passport when OCR drops or adds a character in the second line', () => {
  const dropped = second.replace('L898902C3', 'L89892C3')
  const added = second.replace('L898902C3', 'L8989022C3')

  for (const line of [dropped, added, `  ${dropped.slice(0, 40)}`]) {
    const evidence = readLikelyPassportMrz([first, line])

    assert.equal(evidence.likely, true)
    assert.deepEqual(evidence.passed, ['birthDate', 'expiryDate'])
    assert.equal(evidence.key, '740812120415')
  }

  assert.equal(readLikelyPassportMrz([first, second]).key, '740812120415')
  assert.notEqual(readLikelyPassportMrz([first, dropped.replace('7408122', '7408123')])?.likely, true)
})

test('recognizes a likely passport when OCR misreads the sex or nationality', () => {
  for (const line of [second.replace('7408122F', '7408122H'), second.replace('UTO7408', '3TO7408'),
    second.replace('L898902C36UTO7408122F', 'L89892C36U3O7408122H')]) {
    const evidence = readLikelyPassportMrz([first, line])

    assert.equal(evidence.likely, true)
    assert.equal(evidence.key, '740812120415')
  }
})

test('does not take prose starting with P for the passport name line', () => {
  assert.equal(likelyPassportMrz(`PAGE 12\n${second}`), false)
  assert.equal(likelyPassportMrz(`PRICE LIST FOR 2027\n${second}`), false)
})
