// Prints the names a component bundle exports, as a JSON array.
//
//   node exports.mjs <bundle folder> <namespace> <main file> [<main file> ...]
//
// The page has only what Dash loads before a component package: React, ReactDOM and PropTypes.
// It has no network. Files come from the bundle folder.
import fs from 'node:fs';
import path from 'node:path';
import {createRequire} from 'node:module';
import {chromium} from 'playwright';

const [folder, namespace, ...files] = process.argv.slice(2);
const root = fs.realpathSync(folder);
const require = createRequire(import.meta.url);
const umd = (name, file) => path.join(path.dirname(require.resolve(`${name}/package.json`)), file);
const libraries = [
    umd('react', 'umd/react.production.min.js'),
    umd('react-dom', 'umd/react-dom.production.min.js'),
    umd('prop-types', 'prop-types.min.js')
];

const browser = await chromium.launch();
try {
    const page = await browser.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.route('**/*', route => {
        const url = new URL(route.request().url());
        if (url.origin !== 'http://bundle.test') return route.abort();
        if (url.pathname === '/') return route.fulfill({contentType: 'text/html', body: '<!doctype html><body></body>'});
        const file = path.join(root, decodeURIComponent(url.pathname));
        if (!file.startsWith(root + path.sep) || !fs.existsSync(file)) return route.fulfill({status: 404});
        return route.fulfill({path: file});
    });
    await page.goto('http://bundle.test/');
    for (const file of libraries) await page.addScriptTag({path: file});
    for (const file of files) await page.addScriptTag({url: '/' + file.split('/').map(encodeURIComponent).join('/')});
    const names = await page.evaluate(name => window[name] && Object.keys(window[name]), namespace);
    if (!names) {
        console.error([`The bundle does not define window.${namespace}.`, ...errors].join('\n'));
        process.exitCode = 1;
    } else {
        console.log(JSON.stringify(names.sort()));
    }
} finally {
    await browser.close();
}
