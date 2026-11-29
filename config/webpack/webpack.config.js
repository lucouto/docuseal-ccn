const { config, generateWebpackConfig, merge } = require('shakapacker')
const BundleAnalyzerPlugin = require('webpack-bundle-analyzer').BundleAnalyzerPlugin
const { VueLoaderPlugin } = require('vue-loader')
const { readFile } = require('node:fs/promises')
const { basename, resolve } = require('node:path')
const { promisify } = require('node:util')
const gzip = promisify(require('node:zlib').gzip)
const { Compilation, DefinePlugin, sources } = require('webpack')

const passportOcrPath = 'passport-ocr/v7.0.0-eng1.0.0/'
const passportOcrFiles = [
  'tesseract.js/dist/worker.min.js',
  'tesseract.js/dist/worker.min.js.LICENSE.txt',
  // Tesseract chooses a self-contained WASM build based on the engine and the device's SIMD support.
  'tesseract.js-core/tesseract-core.wasm.js',
  'tesseract.js-core/tesseract-core-simd.wasm.js',
  'tesseract.js-core/tesseract-core-relaxedsimd.wasm.js',
  'tesseract.js-core/tesseract-core-lstm.wasm.js',
  'tesseract.js-core/tesseract-core-simd-lstm.wasm.js',
  'tesseract.js-core/tesseract-core-relaxedsimd-lstm.wasm.js',
  '@tesseract.js-data/eng/4.0.0/eng.traineddata.gz'
].map((file) => require.resolve(file))
const passportOcrModels = [
  // DoubangoTelecom/tesseractMRZ (BSD-3-Clause) and Shreeshrii/tessdata_ocrb (Apache-2.0).
  'mrz.traineddata',
  'LICENSE-mrz-doubango.txt',
  'ocrb.traineddata',
  'LICENSE-ocrb-shreeshrii.txt'
].map((file) => resolve(__dirname, '../../vendor/passport-ocr-models', file))

const configs = generateWebpackConfig({
  resolve: {
    extensions: ['.css', '.scss', '.vue']
  },
  performance: {
    maxEntrypointSize: 0
  },
  optimization: {
    runtimeChunk: false,
    concatenateModules: !process.env.BUNDLE_ANALYZE,
    splitChunks: {
      chunks (chunk) {
        return chunk.name !== 'rollbar' && chunk.name !== 'dynamic-editor'
      },
      cacheGroups: {
        default: false,
        applicationVendors: {
          test: /\/node_modules\//,
          chunks: chunk => chunk.name === 'application'
        },
        drawVendors: {
          test: /\/node_modules\//,
          chunks: chunk => chunk.name === 'draw'
        },
        formVendors: {
          test: /\/node_modules\//,
          chunks: chunk => chunk.name === 'form'
        }
      }
    }
  },
  plugins: [
    process.env.BUNDLE_ANALYZE && new BundleAnalyzerPlugin(),
    new VueLoaderPlugin(),
    new DefinePlugin({ __PASSPORT_OCR_PATH__: JSON.stringify(config.publicPathWithoutCDN + passportOcrPath) }),
    {
      apply (compiler) {
        compiler.hooks.thisCompilation.tap('PassportOcrAssets', (compilation) => {
          compilation.hooks.processAssets.tapPromise({
            name: 'PassportOcrAssets',
            stage: Compilation.PROCESS_ASSETS_STAGE_ADDITIONAL
          }, () => Promise.all([...passportOcrFiles, ...passportOcrModels].map(async (file) => {
            compilation.fileDependencies.add(file)
            const contents = await readFile(file)
            const compress = file.endsWith('.traineddata')
            const name = basename(file) + (compress ? '.gz' : '')

            compilation.emitAsset(passportOcrPath + name, new sources.RawSource(compress ? await gzip(contents) : contents), {
              minimized: true
            })
          })))
        })
      }
    }
  ].filter(Boolean)
})

configs.module.rules[3].exclude = /dynamic_styles\.scss$/

configs.module = merge({
  rules: [
    {
      test: /dynamic_styles\.scss$/,
      use: ['css-loader', 'postcss-loader', 'sass-loader']
    },
    {
      test: /\.vue$/,
      use: [{
        loader: 'vue-loader',
        options: {
          compilerOptions: {
            isCustomElement: tag => tag.includes('-')
          }
        }
      }]
    }
  ]
}, configs.module)

module.exports = configs
