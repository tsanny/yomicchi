// Writes two Yomitan settings samples for the import test, starting from options-schema.json defaults:
// Tests/yomitan-settings-v73.json (a settings export with cardFormats) and Tests/yomitan-settings-legacy.json
// (bare options in the shape before v53: anki.terms with string fields, one custom JSON audio URL).
// Usage: node tools/make-yomitan-settings-samples.mjs <yomitan-checkout> <repo-root>
import {readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const [yomitan, root] = process.argv.slice(2).map((p) => resolve(p));
if (!yomitan || !root) {
    console.error('usage: node tools/make-yomitan-settings-samples.mjs <yomitan-checkout> <repo-root>');
    process.exit(2);
}
const {JsonSchema} = await import(pathToFileURL(join(yomitan, 'ext/js/data/json-schema.js')).href);
const schema = new JsonSchema(JSON.parse(readFileSync(join(yomitan, 'ext/data/schemas/options-schema.json'), 'utf8')));
const defaults = () => schema.getValidValueOrDefault();

const lapis = {
    Expression: '{expression}', ExpressionFurigana: '{furigana-plain}', ExpressionReading: '{reading}', ExpressionAudio: '{audio}',
    SelectionText: '{popup-selection-text}', MainDefinition: '{single-glossary-jmdict-english}', DefinitionPicture: '',
    Sentence: '{cloze-prefix}<b>{cloze-body}</b>{cloze-suffix}', SentenceFurigana: '', SentenceAudio: '', Picture: '',
    Glossary: '{glossary}', Hint: '', IsWordAndSentenceCard: '', IsClickCard: 'T', IsSentenceCard: '', IsAudioCard: '',
    PitchPosition: '{pitch-accent-positions}', PitchCategories: '{pitch-accent-categories}', Frequency: '{frequencies}',
    FreqSort: '{frequency-harmonic-rank}', MiscInfo: '{document-title}',
};

// Current shape: profile 1 is the current one and carries the Lapis card format.
const options = defaults();
options.version = 73;
options.profiles.push(structuredClone(options.profiles[0]));
options.profiles[0].name = 'Monolingual';
options.profiles[1].name = 'Bilingual';
options.profileCurrent = 1;
const profile = options.profiles[1].options;
Object.assign(profile.anki, {server: 'http://127.0.0.1:8765', apiKey: 'sample-key', tags: ['mined'], duplicateScope: 'deck-root'});
Object.assign(profile.anki.cardFormats[0], {
    deck: 'Japanese::Vocabulary::Mining Deck',
    model: 'Lapis',
    fields: Object.fromEntries(Object.entries(lapis).map(([name, value]) => [name, {value, overwriteMode: 'coalesce'}])),
});
profile.audio.sources = [
    {type: 'jpod101', url: '', voice: ''},
    {type: 'custom-json', url: 'http://localhost:8770/?term={term}&reading={reading}', voice: ''},
];
profile.general.compactTags = true;
writeFileSync(join(root, 'Tests/yomitan-settings-v73.json'), JSON.stringify({version: 1, date: 0, options}, null, 1) + '\n');

// Old shape, as the options-util.js migrations undo it: anki.terms with string fields, string audio sources.
const legacy = defaults();
legacy.version = 50;
const old = legacy.profiles[0].options;
old.anki = {
    enable: true, server: 'http://127.0.0.1:8765', tags: ['yomichan'], duplicateScope: 'deck',
    terms: {deck: 'Mining', model: 'Basic', fields: {Front: '{expression}', Back: '{glossary}', Reading: '{furigana-plain}'}},
    kanji: {deck: '', model: '', fields: {}},
};
old.audio = {
    enabled: true, sources: ['jpod101', 'custom'], customSourceType: 'json',
    customSourceUrl: 'http://localhost:8770/?term={expression}&reading={reading}',
};
writeFileSync(join(root, 'Tests/yomitan-settings-legacy.json'), JSON.stringify(legacy, null, 1) + '\n');
console.log('wrote Tests/yomitan-settings-v73.json and Tests/yomitan-settings-legacy.json');
