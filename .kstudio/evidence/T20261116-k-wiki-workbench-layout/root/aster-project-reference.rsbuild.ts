import base from '/Users/roylin/code/aster/apps/studio/rsbuild.config.ts'

const root = '/Users/roylin/code/kense/kstudio/.kstudio/evidence/T20261116-k-wiki-workbench-layout/root'
export default {
  ...base,
  source: { ...base.source, entry: { index: `${root}/aster-project-reference.tsx` } },
  resolve: { ...base.resolve, alias: { ...base.resolve.alias, 'react-dom/client': '/Users/roylin/code/aster/apps/studio/node_modules/react-dom/client.js' } },
  output: { ...base.output, distPath: { root: '/tmp/kstudio-wiki-project-reference-20261116', html: 'windows/main' } },
  performance: { ...base.performance, buildCache: false }
}
