const DIGITS = { O: '0', I: '1', L: '1', B: '8', S: '5', Z: '2', G: '6', Q: '0' }
const LETTERS = { 0: 'O', 1: 'I', 8: 'B', 5: 'S', 2: 'Z', 6: 'G' }
const WEIGHTS = [7, 3, 1]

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

function readPair (first, second) {
  if (first[0] !== 'P') return null

  const nameLine = repair(first, LETTERS)
  const dataLine = second.slice(0, 9) + repair(second[9], DIGITS) +
    repair(second.slice(10, 13), LETTERS) + repair(second.slice(13, 20), DIGITS) +
    repair(second[20], LETTERS) + repair(second.slice(21, 28), DIGITS) +
    second.slice(28, 42) + repair(second.slice(42), DIGITS)

  if (!/^P[A-Z<][A-Z][A-Z<]{2}[A-Z][A-Z<]{38}$/.test(nameLine) ||
      !/^[A-Z0-9<]{9}[0-9][A-Z][A-Z<]{2}[0-9<]{6}[0-9][MFX<][0-9]{7}[A-Z0-9<]{14}[0-9<][0-9]$/.test(dataLine) ||
      !/^[A-Z0-9]+<*$/.test(dataLine.slice(0, 9))) return null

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
  const checks = [
    ['documentNumber', dataLine.slice(0, 9), dataLine[9]],
    ['birthDate', fields.birthDate, dataLine[19]],
    ['expiryDate', fields.expiryDate, dataLine[27]],
    ['composite', dataLine.slice(0, 10) + dataLine.slice(13, 20) + dataLine.slice(21, 43), dataLine[43]]
  ]
  const errors = checks.filter(([, value, digit]) => checkDigit(value) !== digit).map(([field]) => field)

  return { valid: errors.length === 0, fields, errors }
}

export function validTd3 (lines) {
  const ocrLines = typeof lines === 'string' ? lines.split(/\r\n?|\n/) : lines
  const candidates = (Array.isArray(ocrLines) ? ocrLines : [])
    .filter((line) => typeof line === 'string')
    .map(cleanLine)
    .filter((line) => /^[A-Z0-9<]{44}$/.test(line))
  let invalidPair

  for (let index = 1; index < candidates.length; index++) {
    const result = readPair(candidates[index - 1], candidates[index])

    if (result?.valid) return result
    if (result && !invalidPair) invalidPair = result
  }

  return invalidPair || { valid: false, fields: null, errors: ['format'] }
}
