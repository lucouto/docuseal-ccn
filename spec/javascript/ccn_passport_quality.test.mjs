import assert from 'node:assert/strict'
import test from 'node:test'
import {
  BLUR_MIN, GLARE_MAX, glareRatio, laplacianVariance
} from '../../app/javascript/submission_form/ccn_passport_quality.js'

function image (pixel, width = 16, height = 16) {
  const data = new Uint8ClampedArray(width * height * 4)

  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      data.set([...pixel(x, y), 255], (y * width + x) * 4)
    }
  }

  return { width, height, data }
}

test('a flat gray image has neither glare nor Laplacian variance', () => {
  const flat = image(() => [128, 128, 128])

  assert.equal(glareRatio(flat), 0)
  assert.equal(laplacianVariance(flat), 0)
})

test('glare counts only pixels where all three channels exceed the threshold', () => {
  const blob = image((x, y) => x < 4 && y < 4 ? [255, 255, 255] : [255, 250, 251])

  assert.equal(glareRatio(blob), 1 / 16)
  assert.ok(glareRatio(blob) > GLARE_MAX)
  assert.equal(glareRatio(blob, 249), 1)
})

test('Laplacian variance falls when a checkerboard is blurred', () => {
  const checkerboard = (x, y) => (x + y) % 2 ? 220 : 40
  const gray = (value) => [value, value, value]
  const sharp = image((x, y) => gray(checkerboard(x, y)))
  const blurred = image((x, y) => gray((
    checkerboard(x, y) + checkerboard(x + 1, y) +
    checkerboard(x, y + 1) + checkerboard(x + 1, y + 1)
  ) / 4))

  assert.ok(laplacianVariance(sharp) > BLUR_MIN)
  assert.ok(laplacianVariance(blurred) < BLUR_MIN)
})
