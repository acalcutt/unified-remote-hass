const { build, context } = require('esbuild');
const fs = require('fs');
const path = require('path');

const watch = process.argv.includes('--watch');
// the integration serves this copy of the card, so HACS installs both together
const integrationCopy = path.resolve(__dirname, '../custom_components/unified_remote/www/unified-remote-card.js');

const copyToIntegration = {
  name: 'copy-to-integration',
  setup(b) {
    b.onEnd((result) => {
      if (result.errors.length) return;
      fs.mkdirSync(path.dirname(integrationCopy), { recursive: true });
      fs.copyFileSync(b.initialOptions.outfile, integrationCopy);
    });
  },
};

async function run() {
  const options = {
    entryPoints: [path.resolve(__dirname, '../src/unified-remote-card.ts')],
    outfile: path.resolve(__dirname, '../dist/unified-remote-card.js'),
    bundle: true,
    minify: true,
    sourcemap: false,
    format: 'esm',
    target: ['es2020'],
    treeShaking: true,
    plugins: [copyToIntegration],
  };

  if (watch) {
    const ctx = await context(options);
    await ctx.watch();
    console.log('Watching for changes...');
  } else {
    await build(options);
    console.log('Build complete → dist/unified-remote-card.js and custom_components/unified_remote/www/');
  }
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
