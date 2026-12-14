// Generate the immutable JavaScript payloads used by the Supabase connector deployment.
// Run with Node 22: node supabase/deploy/build.cjs
const fs = require('node:fs');
const {stripTypeScriptTypes} = require('node:module');
for (const name of ['generate-feed','shared-generate','post-image']) {
 const source = fs.readFileSync(`supabase/functions/${name}/index.ts`, 'utf8');
 fs.writeFileSync(`supabase/deploy/${name}.js`, stripTypeScriptTypes(source, {mode:'strip'}));
}
