export const GLARE_MAX = 0.05
// Variance measured on the guide image downscaled to at most 800 pixels wide.
export const BLUR_MIN = 40

export function glareRatio ({ width, height, data }, threshold = 250) {
  const pixels = width * height
  let bright = 0

  for (let index = 0; index < pixels * 4; index += 4) {
    if (data[index] > threshold && data[index + 1] > threshold && data[index + 2] > threshold) bright++
  }

  return pixels ? bright / pixels : 0
}

export function laplacianVariance ({ width, height, data }) {
  if (width < 3 || height < 3) return 0

  const grayscale = new Float32Array(width * height)

  for (let index = 0; index < grayscale.length; index++) {
    const offset = index * 4

    grayscale[index] = 0.299 * data[offset] + 0.587 * data[offset + 1] + 0.114 * data[offset + 2]
  }

  let sum = 0
  let squared = 0

  for (let y = 1; y < height - 1; y++) {
    for (let x = 1; x < width - 1; x++) {
      const index = y * width + x
      const value = grayscale[index - width] + grayscale[index + width] +
        grayscale[index - 1] + grayscale[index + 1] - 4 * grayscale[index]

      sum += value
      squared += value * value
    }
  }

  const count = (width - 2) * (height - 2)

  return squared / count - (sum / count) ** 2
}
