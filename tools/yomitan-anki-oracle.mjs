// Renders Anki fields with Yomitan's own AnkiNoteBuilder, AnkiTemplateRenderer and default templates.
// It is the oracle for the Swift marker renderer.
//
// One-time setup (Y = Yomitan checkout). Installs only what the anki path needs into Y/.oracle,
// then builds the four ext/lib bundles it imports, the same way dev/build-libs.js does:
//   npm install --prefix "$Y/.oracle" --no-audit --no-fund esbuild@0.25.1 jsdom@25.0.1 linkedom@0.18.10 \
//     handlebars@4.7.8 kanji-processor@1.0.2 hangul-js@0.2.6 \
//     'yomitan-handlebars@git+https://github.com/yomidevs/yomitan-handlebars.git#12aff5e3550954d7d3a98a5917ff7d579f3cce25'
//   NODE_PATH="$Y/.oracle/node_modules" "$Y/.oracle/node_modules/.bin/esbuild" \
//     "$Y"/dev/lib/{handlebars,linkedom,kanji-processor,hangul-js}.js \
//     --bundle --format=esm --target=es2020 --external:fs --banner:js='// @ts-nocheck' --outdir="$Y/ext/lib"
//
// Usage: node tools/yomitan-anki-oracle.mjs <yomitan-checkout> < input.json > output.json
// Optional input fields beyond the contract: entry.wordClasses (for {part-of-speech}),
// definitions[].dictionaryAlias / id, tag score / notes, termTags[].dictionary.
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {join, resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

if (!process.argv[2]) {
    console.error('usage: node tools/yomitan-anki-oracle.mjs <yomitan-checkout> < input.json');
    process.exit(2);
}
const ext = join(resolve(process.argv[2]), 'ext');
const {JSDOM} = createRequire(join(ext, '../.oracle/'))('jsdom');
const {window} = new JSDOM('');
globalThis.document = window.document; // read by {popup-selection-text}
globalThis.location = window.location; // internal links read it, then the Anki renderer writes '#'
// Yomitan fetches its style JSON by extension-root path.
globalThis.fetch = async (url) => {
    const text = readFileSync(join(ext, String(url)), 'utf8');
    return {ok: true, status: 200, text: async () => text, json: async () => JSON.parse(text)};
};
const load = (path) => import(pathToFileURL(join(ext, 'js', path)).href);
const [{AnkiNoteBuilder}, {AnkiTemplateRenderer}, {Translator}, {distributeFuriganaInflected}, {getDynamicTemplates}] = await Promise.all([
    load('data/anki-note-builder.js'),
    load('templates/anki-template-renderer.js'),
    load('language/translator.js'),
    load('language/ja/japanese.js'),
    load('data/anki-template-util.js'),
]);

const {entry: e, context, options, fields, parse = [], media = {}} = JSON.parse(readFileSync(0, 'utf8'));

// Build the entry with Translator's own factories, tag grouping, redundancy flags and inflection names.
const tr = new Translator(null);
tr.prepare();
const tag = (t, dictionary) => tr._createTag({category: t.category, order: t.order, score: t.score, notes: t.notes}, t.name, dictionary);
const source = tr._createSource(e.source, e.source, e.deinflected, 'exact', 'term', true);
const headword = tr._createTermHeadword(0, e.term, e.reading || e.term, [source],
    (e.termTags ?? []).map((t) => tag(t, t.dictionary ?? e.definitions[0]?.dictionary ?? '')), e.wordClasses ?? []);
const definitions = e.definitions.map((d, i) => tr._createTermDefinition(i, [0], d.dictionary, d.dictionaryIndex,
    d.dictionaryAlias ?? d.dictionary, d.id ?? i, d.score, [d.sequence ?? -1], true, d.tags.map((t) => tag(t, d.dictionary)), d.glossary));
const raw = tr._createTermDictionaryEntry(true, [[]],
    (e.inflections?.length ? e.inflections : [[]]).map((rules) => ({source: 'algorithm', inflectionRules: rules})),
    Math.max(...definitions.map((d) => d.score)), Math.min(...definitions.map((d) => d.dictionaryIndex)),
    definitions[0].dictionaryAlias, e.deinflected === e.term ? 1 : 0, false, e.source.length, [headword], definitions);
raw.frequencies = (e.frequencies ?? []).map((f, i) => tr._createTermFrequency(i, 0, f.dictionary, f.dictionaryIndex,
    f.dictionaryAlias ?? f.dictionary, f.hasReading, f.value, f.displayValue ?? null, f.displayValueParsed ?? false, f.frequencyMode));
tr._groupTags([headword, ...definitions]);
tr._flagRedundantDefinitionTags(definitions);
const [dictionaryEntry] = tr._addUserFacingInflections('ja', [raw]);

// Sentence segmentation in the scanning-parser shape: adjacent unmatched tokens merge, as in Backend._textParseScanning.
const content = [];
let loose = null;
for (const {text, term, reading} of parse) {
    if (typeof term === 'string') {
        content.push(distributeFuriganaInflected(term, reading || term, text));
        loose = null;
    } else if (loose !== null) {
        loose.text += text;
    } else {
        content.push([loose = {text, reading: ''}]);
    }
}
const api = {
    parseText: async () => [{id: 'scan', source: 'scanning-parser', dictionary: null, index: 0, content}],
    injectAnkiNoteMedia: async (_timestamp, _details, audio, screenshot) => ({
        audioFileName: audio !== null ? media.audio ?? null : null,
        screenshotFileName: screenshot !== null ? media.screenshot ?? null : null,
        clipboardImageFileName: null,
        clipboardText: null,
        dictionaryMedia: [],
        errors: [],
    }),
};

const dictNames = (list) => new Set(list.map((x) => x.dictionary));
const termDicts = dictNames(definitions);
const freqDicts = dictNames(raw.frequencies);
const allDicts = [...new Set([...termDicts, ...freqDicts])];
const template = readFileSync(join(ext, 'data/templates/default-anki-field-templates.handlebars'), 'utf8') + getDynamicTemplates(
    {dictionaries: allDicts.map((name) => ({name, enabled: true}))},
    allDicts.map((title) => ({title, counts: {terms: {total: termDicts.has(title) ? 1 : 0}, termMeta: {freq: freqDicts.has(title) ? 1 : 0}}})),
);

const renderer = new AnkiTemplateRenderer(window.document, window);
await renderer.prepare();
const builder = new AnkiNoteBuilder(api, renderer.templateRenderer);
const details = {
    dictionaryEntry,
    cardFormat: {
        type: 'term', name: 'oracle', deck: 'Default', model: 'Oracle', icon: 'big-circle',
        fields: Object.fromEntries(Object.entries(fields).map(([k, value]) => [k, {value, overwriteMode: 'coalesce'}])),
    },
    context,
    template,
    resultOutputMode: options.resultOutputMode,
    glossaryLayoutMode: options.glossaryLayoutMode,
    compactTags: options.compactTags,
    dictionaryStylesMap: new Map(),
};
// Pass 1 collects requirements; pass 2 injects media and text furigana, as DisplayAnki does.
const {requirements} = await builder.createNote({...details, requirements: [], mediaOptions: null});
const {note, errors} = await builder.createNote({
    ...details,
    requirements,
    mediaOptions: {
        audio: {sources: [], preferredAudioIndex: null, idleTimeout: null, languageSummary: null, enableDefaultAudioSources: true},
        screenshot: {format: 'png', quality: 92, contentOrigin: {tabId: 0, frameId: 0}},
        textParsing: {optionsContext: {index: 0}, scanLength: 16},
    },
});
process.stdout.write(JSON.stringify({fields: note.fields, errors: errors.map((x) => String(x?.message ?? x))}, null, 2) + '\n');
