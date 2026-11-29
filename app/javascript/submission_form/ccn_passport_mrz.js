const DIGITS = { O: '0', I: '1', L: '1', B: '8', S: '5', Z: '2', G: '6', Q: '0' }
const LETTERS = { 0: 'O', 1: 'I', 8: 'B', 5: 'S', 2: 'Z', 6: 'G' }
const WEIGHTS = [7, 3, 1]
const DOCUMENT_NUMBER = /^[A-Z0-9]+<*$/
const FIELD_CHECK_COUNT = 3

function cleanLine (line) {
  return line.toUpperCase().replace(/\s/g, '').replace(/[‹«〈＜]/g, '<')
}

function repair (text, substitutions) {
  return Array.from(text, (char) => substitutions[char] || char).join('')
}

function checkDigit (text) {
  let sum = 0

  for (let index = 0; index < text.length; index++) {
    const char = text.charCodeAt(index)
    const value = char === 60 ? 0 : char < 65 ? char - 48 : char - 55

    sum += value * WEIGHTS[index % WEIGHTS.length]
  }

  return String(sum % 10)
}

function repairDataLine (second) {
  return second.slice(0, 9) + repair(second[9], DIGITS) +
    repair(second.slice(10, 13), LETTERS) + repair(second.slice(13, 20), DIGITS) +
    repair(second[20], LETTERS) + repair(second.slice(21, 28), DIGITS) +
    second.slice(28, 42) + repair(second.slice(42), DIGITS)
}

function dataChecks (line) {
  const checks = [
    ['documentNumber', line.slice(0, 9), line[9], DOCUMENT_NUMBER],
    ['birthDate', line.slice(13, 19), line[19], /^[0-9<]{6}$/],
    ['expiryDate', line.slice(21, 27), line[27], /^[0-9]{6}$/],
    ['composite', line.slice(0, 10) + line.slice(13, 20) + line.slice(21, 43), line[43], /^[A-Z0-9<]+$/]
  ]

  return checks.map(([field, value, digit, format]) => [field, format.test(value) && checkDigit(value) === digit])
}

function readPair (first, second) {
  if (first[0] !== 'P') return null

  const nameLine = repair(first, LETTERS)
  const dataLine = repairDataLine(second)

  if (!/^P[A-Z<][A-Z][A-Z<]{2}[A-Z][A-Z<]{38}$/.test(nameLine) ||
      !/^[A-Z0-9<]{9}[0-9][A-Z][A-Z<]{2}[0-9<]{6}[0-9][MFX<][0-9]{7}[A-Z0-9<]{14}[0-9<][0-9]$/.test(dataLine) ||
      !DOCUMENT_NUMBER.test(dataLine.slice(0, 9))) return null

  const [surname, givenNames = ''] = nameLine.slice(5).split(/<<+/, 2)
  const fields = {
    documentNumber: dataLine.slice(0, 9).replace(/<+$/, ''),
    nationality: dataLine.slice(10, 13).replace(/<+$/, ''),
    birthDate: dataLine.slice(13, 19),
    sex: dataLine[20],
    expiryDate: dataLine.slice(21, 27),
    surname: surname.replace(/<+/g, ' ').trim(),
    givenNames: givenNames.replace(/<+/g, ' ').trim()
  }
  const errors = dataChecks(dataLine).filter(([, passed]) => !passed).map(([field]) => field)

  return { valid: errors.length === 0, fields, errors }
}

function normalizedLines (lines) {
  const ocrLines = typeof lines === 'string' ? lines.split(/\r\n?|\n/) : lines

  return (Array.isArray(ocrLines) ? ocrLines : [])
    .filter((line) => typeof line === 'string')
    .map(cleanLine)
}

export function validTd3 (lines) {
  const candidates = normalizedLines(lines).filter((line) => /^[A-Z0-9<]{44}$/.test(line))
  let invalidPair

  for (let index = 1; index < candidates.length; index++) {
    const result = readPair(candidates[index - 1], candidates[index])

    if (result?.valid) return result
    if (result && !invalidPair) invalidPair = result
  }

  return invalidPair || { valid: false, fields: null, errors: ['format'] }
}

// OCR often drops or adds a character in the second line (staging test rc.5, 2026-11-28: "YF116775" read as
// "YV16775"), which shifts every fixed TD3 position. Find the nationality, birth date, sex and expiry block wherever
// it sits and check its two check digits; the document number counts only when the ten characters before it agree.
// Nationality and sex carry no check digit and OCR misreads them ("M" as "H", "BRA" as "3RA", staging test rc.6), so
// any character is accepted there: the two date check digits and two agreeing reads carry the decision.
function anchoredChecks (line) {
  for (let index = 0; index + 18 <= line.length; index++) {
    const nationality = repair(line.slice(index, index + 3), LETTERS)
    const birth = repair(line.slice(index + 3, index + 10), DIGITS)
    const sex = repair(line[index + 10], LETTERS)
    const expiry = repair(line.slice(index + 11, index + 18), DIGITS)

    if (!/^[A-Z0-9<]{3}$/.test(nationality) || !/^[0-9<]{6}[0-9]$/.test(birth) || !/^[A-Z0-9<]$/.test(sex) ||
        !/^[0-9]{7}$/.test(expiry) || checkDigit(birth.slice(0, 6)) !== birth[6] ||
        checkDigit(expiry.slice(0, 6)) !== expiry[6]) continue

    const number = index >= 10 ? line.slice(index - 10, index) : ''
    const documentOk = DOCUMENT_NUMBER.test(number.slice(0, 9)) && checkDigit(number.slice(0, 9)) === repair(number[9], DIGITS)

    return {
      fieldCount: documentOk ? 3 : 2,
      passed: [...(documentOk ? ['documentNumber'] : []), 'birthDate', 'expiryDate'],
      documentNumber: documentOk ? number.slice(0, 9).replace(/<+$/, '') : null,
      key: birth.slice(0, 6) + expiry.slice(0, 6)
    }
  }

  return null
}

function positionalChecks (line) {
  if (line.length !== 44) return null

  const dataLine = repairDataLine(line)

  // The unchecked positions may contain OCR noise, but the TD3 field offsets must line up.
  if (!/^[A-Z0-9<]{9}.[A-Z0-9<]{9}.[A-Z0-9<]{7}.{17}$/.test(dataLine)) return null

  const checks = dataChecks(dataLine)
  const passed = checks.filter(([, ok]) => ok).map(([field]) => field)
  const datesOk = passed.includes('birthDate') && passed.includes('expiryDate')

  return {
    fieldCount: checks.slice(0, FIELD_CHECK_COUNT).filter(([, ok]) => ok).length,
    passed,
    documentNumber: passed.includes('documentNumber') ? dataLine.slice(0, 9).replace(/<+$/, '') : null,
    key: datesOk ? dataLine.slice(13, 19) + dataLine.slice(21, 27) : null
  }
}

export function readLikelyPassportMrz (lines) {
  let sawPassportLine = false
  let best = null

  for (const line of normalizedLines(lines)) {
    if (sawPassportLine) {
      for (const candidate of [positionalChecks(line), anchoredChecks(line)]) {
        if (candidate && (!best || candidate.fieldCount > best.fieldCount)) best = candidate
      }
    }

    // A TD3 name line: starts with P and carries "<" fillers (review: prose such as "PAGE" or "PRICE" must not count).
    if (/^P[A-Z0-9<]/.test(line) && line.length >= 10 && line.includes('<')) sawPassportLine = true
  }

  return best && { ...best, likely: best.fieldCount >= 2 }
}

export function likelyPassportMrz (lines) {
  return readLikelyPassportMrz(lines)?.likely === true
}
