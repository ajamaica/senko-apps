// Senko Code Phase 2 review mocks. Static, coded mockups: no network, no storage, no app code.
// URL: index.html?screen=<id>&theme=light|dark&platform=ios|android&kind=phone|duo|ipad|duoOpen|tablet[&failure=<kind>][&ids=1]
// Without `screen`, the page shows a review board of every screen for the chosen kind, platform and theme.

// ---------- Syntax palette (copy of src/shared/code/ui/syntax-palette.json; render.py asserts they match) ----------
const PALETTE = {
  light: {
    'attribute': '#8A5300', 'boolean': '#5B4B9E', 'comment': '#6F6553', 'comment.documentation': '#655B49',
    'constant': '#5B4B9E', 'constant.builtin': '#5B4B9E', 'constructor': '#1D6A6A', 'embedded': '#332F27',
    'escape': '#8A5300', 'function': '#2F578A', 'function.builtin': '#2F578A', 'function.macro': '#8A3F6E',
    'function.method': '#2F578A', 'keyword': '#AA421D', 'keyword.control': '#AA421D', 'keyword.directive': '#8A3F6E',
    'keyword.function': '#AA421D', 'keyword.import': '#AA421D', 'keyword.modifier': '#AA421D', 'keyword.operator': '#AA421D',
    'keyword.return': '#AA421D', 'keyword.type': '#AA421D', 'label': '#8A5300', 'markup.bold': '#332F27',
    'markup.heading': '#AA421D', 'markup.italic': '#332F27', 'markup.link': '#2F578A', 'markup.raw': '#4D6B26',
    'module': '#5E4E36', 'number': '#5B4B9E', 'operator': '#8A4A26', 'property': '#7A4B1A', 'punctuation': '#655B4D',
    'punctuation.bracket': '#655B4D', 'punctuation.delimiter': '#655B4D', 'punctuation.special': '#AA421D',
    'string': '#4D6B26', 'string.escape': '#8A5300', 'string.regex': '#8A5300', 'string.special': '#5A6418',
    'tag': '#A3361C', 'type': '#1D6A6A', 'type.builtin': '#1D6A6A', 'variable': '#332F27', 'variable.builtin': '#8E3B5E',
    'variable.parameter': '#6A4C2C',
  },
  dark: {
    'attribute': '#E9C46F', 'boolean': '#C6B8F2', 'comment': '#A69B89', 'comment.documentation': '#B3A894',
    'constant': '#C6B8F2', 'constant.builtin': '#C6B8F2', 'constructor': '#86D0C3', 'embedded': '#F2EADF',
    'escape': '#E9C46F', 'function': '#93BAE9', 'function.builtin': '#93BAE9', 'function.macro': '#E7A8D0',
    'function.method': '#93BAE9', 'keyword': '#FFAB7D', 'keyword.control': '#FFAB7D', 'keyword.directive': '#E7A8D0',
    'keyword.function': '#FFAB7D', 'keyword.import': '#FFAB7D', 'keyword.modifier': '#FFAB7D', 'keyword.operator': '#FFAB7D',
    'keyword.return': '#FFAB7D', 'keyword.type': '#FFAB7D', 'label': '#E9C46F', 'markup.bold': '#F2EADF',
    'markup.heading': '#FFAB7D', 'markup.italic': '#F2EADF', 'markup.link': '#93BAE9', 'markup.raw': '#B8CC8A',
    'module': '#DCCBB2', 'number': '#C6B8F2', 'operator': '#E6B394', 'property': '#EBC596', 'punctuation': '#BCB1A1',
    'punctuation.bracket': '#BCB1A1', 'punctuation.delimiter': '#BCB1A1', 'punctuation.special': '#FFAB7D',
    'string': '#B8CC8A', 'string.escape': '#E9C46F', 'string.regex': '#E9C46F', 'string.special': '#D4D58C',
    'tag': '#FF9C77', 'type': '#86D0C3', 'type.builtin': '#86D0C3', 'variable': '#F2EADF', 'variable.builtin': '#EFA3BE',
    'variable.parameter': '#E8D2B5',
  },
};
// The editor background each palette is measured against (iOS `surface` / Android `surfaceContainer` in light,
// the canvas in dark), and the current-line tint drawn over it.
const EDITOR_BG = { light: { editor: '#FFFCF6', curline: '#F5EEE2' }, dark: { editor: '#201E1A', curline: '#2A2721' } };

// ---------- Icons (24 × 24 line drawings; the native names are in docs/design/code/icons.md) ----------
const dot = (x, y, r = 1.35) => `<circle cx="${x}" cy="${y}" r="${r}" fill="currentColor" stroke="none"/>`;
const DOC = '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/>';
const FOLDER = '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>';
const ICONS = {
  x: '<path d="M6 6l12 12M18 6 6 18"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  more: dot(5.5, 12) + dot(12, 12) + dot(18.5, 12),
  search: '<circle cx="11" cy="11" r="6.5"/><path d="m16 16 4.5 4.5"/>',
  quickOpen: '<path d="M12 21H7a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h7l5 5v3"/><path d="M14 3v5h5"/><circle cx="16" cy="16" r="3.2"/><path d="m18.4 18.4 2.6 2.6"/>',
  folder: FOLDER,
  folderOpen: '<path d="M4 19V6a1.5 1.5 0 0 1 1.5-1.5h3.8l2 2h6.2A1.5 1.5 0 0 1 19 8v2"/><path d="M4 19l2.5-7.2A1.5 1.5 0 0 1 7.9 10.8H21L18.3 19z"/>',
  newFolder: FOLDER + '<path d="M12 10v6M9 13h6"/>',
  doc: DOC,
  docText: DOC + '<path d="M9 13h6M9 17h4"/>',
  newFile: DOC + '<path d="M12 11v6M9 14h6"/>',
  binary: DOC + '<path d="M10 12.6a2 2 0 1 1 2.8 1.8c-.5.3-.8.7-.8 1.3M12 18.2v.3"/>',
  chevR: '<path d="m9 6 6 6-6 6"/>', chevD: '<path d="m6 9 6 6 6-6"/>', chevU: '<path d="m6 15 6-6 6 6"/>', chevL: '<path d="m15 6-6 6 6 6"/>',
  code: '<path d="m8 7-5 5 5 5M16 7l5 5-5 5M13.5 4.5l-3 15"/>',
  branch: '<circle cx="6.5" cy="5.5" r="2"/><circle cx="6.5" cy="18.5" r="2"/><circle cx="17.5" cy="7.5" r="2"/><path d="M6.5 7.5v9M17.5 9.5c0 4.5-7 3.5-10.2 7.4"/>',
  play: '<path d="M7.5 5.5v13l11-6.5z"/>',
  terminal: '<rect x="3" y="4.5" width="18" height="15" rx="2.5"/><path d="m7 9.5 3 2.5-3 2.5M12.5 15H17"/>',
  lock: '<rect x="5" y="10.5" width="14" height="10" rx="2"/><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3"/>',
  warn: '<path d="M12 4 2.8 19.5h18.4z"/><path d="M12 10v4.5M12 17v.2"/>',
  alert: '<circle cx="12" cy="12" r="9"/><path d="M12 7.5v5.5M12 16.2v.3"/>',
  refresh: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3"/><path d="M19.5 4.5v4.5H15"/>',
  check: '<path d="m5 12.5 4.5 4.5L19 7.5"/>',
  hideKeyboard: '<rect x="3" y="3.5" width="18" height="11" rx="2"/><path d="M7 7.5h.01M10.3 7.5h.01M13.7 7.5h.01M17 7.5h.01M8 11h8M9 18l3 3 3-3"/>',
  tab: '<path d="M3 12h13M11.5 7.5 16 12l-4.5 4.5M20 5v14"/>',
  braceL: '<path d="M15 4c-2.5 0-3.4 1-3.4 3v2.4c0 1.6-1 2.6-3 2.6 2 0 3 1 3 2.6V17c0 2 .9 3 3.4 3"/>',
  braceR: '<path d="M9 4c2.5 0 3.4 1 3.4 3v2.4c0 1.6 1 2.6 3 2.6-2 0-3 1-3 2.6V17c0 2-.9 3-3.4 3"/>',
  parenL: '<path d="M14.5 4c-3 2.4-4.5 5-4.5 8s1.5 5.6 4.5 8"/>',
  parenR: '<path d="M9.5 4c3 2.4 4.5 5 4.5 8s-1.5 5.6-4.5 8"/>',
  brackL: '<path d="M14.5 4H10v16h4.5"/>',
  brackR: '<path d="M9.5 4H14v16H9.5"/>',
  quote: '<path d="M9.5 5v5.5M14.5 5v5.5"/>',
  semicolon: dot(12, 8.5, 1.5) + dot(12, 15, 1.5) + '<path d="M13.4 15.3c0 2.1-.8 3.5-2.4 4.5"/>',
  arrowL: '<path d="M19 12H5m6-6-6 6 6 6"/>', arrowR: '<path d="M5 12h14m-6-6 6 6-6 6"/>',
  arrowU: '<path d="M12 19V5m-6 6 6-6 6 6"/>', arrowD: '<path d="M12 5v14m6-6-6 6-6-6"/>',
  undo: '<path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/>',
  redo: '<path d="m15 14 5-5-5-5"/><path d="M20 9H9.5a5.5 5.5 0 0 0 0 11H13"/>',
  goDef: '<path d="M5 4v7a4 4 0 0 0 4 4h10"/><path d="m15 10.5 4.5 4.5-4.5 4.5"/>',
  replace: '<path d="M4.5 10a7.5 7.5 0 0 1 13-3.8L19.5 8"/><path d="M19.5 3.5V8H15"/><path d="M19.5 14a7.5 7.5 0 0 1-13 3.8L4.5 16"/><path d="M4.5 20.5V16H9"/>',
  replaceAll: '<path d="M3.5 6h11M3.5 11h11M3.5 16h6"/><path d="m13.5 16.5 3 3 5-6"/>',
  regex: dot(6.5, 18, 1.7) + '<path d="M15.5 4v10M11 6.5l9 5M20 6.5l-9 5"/>',
  matchCase: '<path d="M2.5 18.5 7 5.5l4.5 13M4.3 14h5.4"/><circle cx="17.5" cy="15.2" r="3.3"/><path d="M20.8 11.5v7"/>',
  wholeWord: '<circle cx="7" cy="12.5" r="2.8"/><path d="M9.8 9.5v6M14.2 6v9.5"/><circle cx="17" cy="12.5" r="2.8"/><path d="M3 20h18"/>',
  filter: '<path d="M4 5h16l-6.2 7.2v5.6L10.2 19.6v-7.4z"/>',
  download: '<circle cx="12" cy="12" r="9"/><path d="M12 7.5v8.5m-4-4 4 4 4-4"/>',
  link: '<path d="M10 14a4.5 4.5 0 0 0 6.4 0l3-3a4.5 4.5 0 0 0-6.4-6.4l-1 1"/><path d="M14 10a4.5 4.5 0 0 0-6.4 0l-3 3a4.5 4.5 0 0 0 6.4 6.4l1-1"/>',
  copy: '<rect x="8.5" y="8.5" width="12" height="12" rx="2"/><path d="M15.5 8.5V5.5a2 2 0 0 0-2-2h-8a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h3"/>',
  sidebar: '<rect x="3" y="4.5" width="18" height="15" rx="2.5"/><path d="M9.5 4.5v15"/>',
  pencil: '<path d="M4 20l1-4.5L15.5 5a2.1 2.1 0 0 1 3 3L8 18.5z"/><path d="M13.5 7l3 3"/>',
  trash: '<path d="M4.5 7h15M9.5 7V4.5h5V7M6.5 7l1 13h9l1-13"/><path d="M10.5 11v5.5M13.5 11v5.5"/>',
  move: FOLDER + '<path d="M9 13h6m-2.5-2.5L15 13l-2.5 2.5"/>',
  removeRecent: '<circle cx="12" cy="12" r="9"/><path d="M9 9l6 6M15 9l-6 6"/>',
  wifiOff: '<path d="M2.5 9a14.5 14.5 0 0 1 19 0M5.5 12.5a10 10 0 0 1 13 0M9 16a5 5 0 0 1 6 0"/><path d="M12 19.5v.1M3.5 3.5l17 17"/>',
  key: '<circle cx="8" cy="15.5" r="4"/><path d="m11 12.5 8.5-8.5M16.5 7l3 3M14 9.5l2 2"/>',
  shield: '<path d="M12 3 4.5 6v5.5c0 4.8 3.2 8.2 7.5 9.5 4.3-1.3 7.5-4.7 7.5-9.5V6z"/><path d="M12 9v4M12 15.8v.2"/>',
  question: '<circle cx="12" cy="12" r="9"/><path d="M9.6 9.5a2.5 2.5 0 1 1 3.4 2.3c-.6.3-1 .8-1 1.5v.6M12 16.6v.3"/>',
  scale: '<path d="M12 4v16M7 20h10M5 7.5h14M5 7.5 2.5 14h5zM19 7.5 16.5 14h5z"/>',
  stop: '<circle cx="12" cy="12" r="9"/><rect x="9" y="9" width="6" height="6" rx="1"/>',
  disk: '<rect x="3" y="13" width="18" height="7" rx="2"/><path d="M5 13 7.2 5h9.6L19 13M7 16.5h.01"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5.5M12 7.8v.2"/>',
};
const icon = (name, cls = '') => `<svg class="icon ${cls}" viewBox="0 0 24 24" aria-hidden="true">${ICONS[name] || ICONS.info}</svg>`;
const MARK_SRC = '../settings-reskin-proposal/assets/senko-mark.svg';
const mark = (cls = '') => `<img class="mark ${cls}" src="${MARK_SRC}" alt="">`;
const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const glyph = g => g === 'mark' ? mark() : icon(g);

// Controls. Every button carries an icon; circle controls carry their label for screen readers.
const circle = (label, ic, id, attrs = '') => `<button class="circle" aria-label="${esc(label)}" data-testid="${id}" ${attrs}><span class="face">${glyph(ic)}</span></button>`;
const action = (label, ic, id, cls = '', attrs = '') => `<button class="action ${cls}" data-testid="${id}" ${attrs}>${glyph(ic)}<span>${esc(label)}</span></button>`;
const chip = (label, ic, id, on = false) => `<button class="chip" aria-pressed="${on}" data-testid="${id}">${icon(ic)}<span>${esc(label)}</span></button>`;

// ---------- Code samples and a small highlighter that emits Phase 1 SCOPES names ----------
const SAMPLES = {
  'NoteStore.swift': { lang: 'swift', text: `import Foundation
import Observation

/// Keeps notes in memory and saves them after a short pause.
@MainActor @Observable
final class NoteStore {
    private(set) var notes: [Note] = []
    private let client: SyncClient
    private var saveTask: Task<Void, Never>?

    init(client: SyncClient) {
        self.client = client
    }

    func update(_ id: Note.ID, body: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].body = body
        notes[index].modified = .now
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            await self.client.push(self.notes)
        }
    }
}` },
  'merge.rs': { lang: 'rust', text: `use crate::note::{Note, NoteId};
use std::collections::HashMap;

/// Keeps the newer edit of every note both sides changed.
pub fn merge(local: &[Note], remote: &[Note]) -> Vec<Note> {
    let mut by_id: HashMap<NoteId, Note> = HashMap::new();
    for note in local.iter().chain(remote) {
        match by_id.get(&note.id) {
            Some(kept) if kept.modified >= note.modified => {}
            _ => {
                by_id.insert(note.id, note.clone());
            }
        }
    }
    let mut merged: Vec<Note> = by_id.into_values().collect();
    merged.sort_by_key(|n| std::cmp::Reverse(n.modified));
    merged
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn newer_edit_wins() {
        let a = Note::new("Groceries", 10);
        let b = Note { modified: 12, ..a.clone() };
        assert_eq!(merge(&[a], &[b.clone()]), vec![b]);
    }
}` },
  'api.ts': { lang: 'ts', text: `import type { Note } from "./notes";

const BASE_URL = "https://api.tidepool.example/v1";
const RETRIES = 3;

export async function fetchNotes(token: string): Promise<Note[]> {
  for (let attempt = 1; attempt <= RETRIES; attempt++) {
    const res = await fetch(\`\${BASE_URL}/notes\`, {
      headers: { Authorization: \`Bearer \${token}\` },
    });
    if (res.ok) {
      return (await res.json()) as Note[];
    }
    if (res.status < 500) break;
  }
  throw new Error("Sync failed\\n");
}

export function sortByModified(notes: Note[]): Note[] {
  return [...notes].sort((a, b) => b.modified - a.modified);
}` },
  'sync-trace.log': { lang: 'plain', text: `2026-11-24T09:14:02.118Z INFO  sync: start (device=ipad-air)
2026-11-24T09:14:02.164Z DEBUG http: GET /v1/notes 200 46ms
2026-11-24T09:14:02.171Z INFO  sync: pulled 42 notes
2026-11-24T09:14:02.172Z DEBUG merge: local=40 remote=42
2026-11-24T09:14:02.175Z DEBUG merge: kept remote "Groceries"
2026-11-24T09:14:02.175Z DEBUG merge: kept local "Trip ideas"
2026-11-24T09:14:02.180Z INFO  sync: pushed 3 notes
2026-11-24T09:14:07.402Z WARN  http: retry 1/3 (status 503)
2026-11-24T09:14:08.913Z DEBUG http: GET /v1/notes 200 51ms
2026-11-24T09:14:08.920Z INFO  sync: pulled 42 notes
2026-11-24T09:14:08.921Z DEBUG merge: nothing changed
2026-11-24T09:15:02.118Z INFO  sync: start (device=ipad-air)
2026-11-24T09:15:02.159Z DEBUG http: GET /v1/notes 200 41ms
2026-11-24T09:15:02.166Z INFO  sync: pulled 43 notes
2026-11-24T09:15:02.167Z DEBUG merge: local=42 remote=43
2026-11-24T09:15:02.171Z DEBUG merge: new remote "Recipes"
2026-11-24T09:15:02.178Z INFO  sync: pushed 0 notes
2026-11-24T09:16:02.118Z INFO  sync: start (device=ipad-air)
2026-11-24T09:16:02.162Z DEBUG http: GET /v1/notes 200 44ms
2026-11-24T09:16:02.169Z INFO  sync: pulled 43 notes
2026-11-24T09:16:02.170Z DEBUG merge: nothing changed
2026-11-24T09:17:02.118Z INFO  sync: start (device=ipad-air)
2026-11-24T09:17:02.160Z DEBUG http: GET /v1/notes 200 42ms
2026-11-24T09:17:02.166Z INFO  sync: pulled 43 notes
2026-11-24T09:17:02.167Z DEBUG merge: nothing changed
2026-11-24T09:18:02.118Z INFO  sync: start (device=ipad-air)` },
};

const KW = {
  swift: {
    'keyword.import': 'import', 'keyword.function': 'func init deinit', 'keyword.type': 'class struct enum protocol extension actor typealias',
    'keyword': 'let var where in', 'keyword.control': 'if guard else for while switch case default break continue throw throws try catch do async await',
    'keyword.return': 'return', 'keyword.modifier': 'private public internal fileprivate final static override mutating weak lazy',
    'keyword.operator': 'as is',
  },
  rust: {
    'keyword.import': 'use', 'keyword.function': 'fn', 'keyword.type': 'struct enum trait impl type', 'keyword': 'let mod where crate super in',
    'keyword.control': 'if else match for while loop break continue', 'keyword.return': 'return', 'keyword.modifier': 'pub mut ref const static',
    'keyword.operator': 'as',
  },
  ts: {
    'keyword.import': 'import export from', 'keyword.function': 'function', 'keyword.type': 'type interface class enum', 'keyword': 'const let var of in',
    'keyword.control': 'if else for while switch case break continue throw try catch async await', 'keyword.return': 'return',
    'keyword.operator': 'new as typeof instanceof',
  },
};
const KWMAP = Object.fromEntries(Object.entries(KW).map(([lang, groups]) => [lang, Object.fromEntries(Object.entries(groups).flatMap(([scope, words]) => words.split(' ').map(w => [w, scope])))]));
const BUILTIN_TYPES = new Set('String Int Bool Double Void Never u8 u16 u32 u64 i32 i64 usize bool str string number boolean void unknown any Promise'.split(' '));
const CONSTS = { swift: 'nil', rust: 'None', ts: 'null undefined' };

function tokenize(line, lang) {
  if (lang === 'plain') return [[null, line]];
  const out = []; let i = 0, prevWord = '', stack = [];
  const push = (scope, text) => { out.push([scope, text]); };
  while (i < line.length) {
    const rest = line.slice(i); let m;
    if ((m = /^\s+/.exec(rest))) { push(null, m[0]); i += m[0].length; continue; }
    if ((m = /^\/\/\/.*/.exec(rest)) && lang !== 'ts') { push('comment.documentation', m[0]); break; }
    if ((m = /^\/\/.*/.exec(rest))) { push('comment', m[0]); break; }
    if ((m = /^"(?:\\.|[^"\\])*"/.exec(rest))) {
      m[0].split(/(\\.)/).forEach(part => part && push(/^\\./.test(part) ? 'string.escape' : 'string', part));
      i += m[0].length; continue;
    }
    if (lang === 'ts' && (m = /^`(?:\\.|[^`])*`/.exec(rest))) {
      m[0].split(/(\$\{[^}]*\})/).forEach(part => {
        if (!part) return;
        if (part.startsWith('${')) { push('punctuation.special', '${'); tokenize(part.slice(2, -1), lang).forEach(t => out.push(t)); push('punctuation.special', '}'); }
        else push('string', part);
      });
      i += m[0].length; continue;
    }
    if (lang === 'swift' && (m = /^@\w+/.exec(rest))) { push('attribute', m[0]); i += m[0].length; continue; }
    if (lang === 'swift' && (m = /^\$\d+/.exec(rest))) { push('variable.builtin', m[0]); i += m[0].length; continue; }
    if (lang === 'rust' && (m = /^#\[[^\]]*\]/.exec(rest))) { push('attribute', m[0]); i += m[0].length; continue; }
    if ((m = /^\d[\d_]*(\.\d+)?/.exec(rest))) { push('number', m[0]); i += m[0].length; continue; }
    if ((m = /^[A-Za-z_]\w*/.exec(rest))) {
      const w = m[0], after = line.slice(i + w.length), before = line[i - 1];
      let scope;
      if (['func', 'fn', 'function'].includes(prevWord)) scope = 'function';
      else if (KWMAP[lang][w]) scope = KWMAP[lang][w];
      else if (w === 'true' || w === 'false') scope = 'boolean';
      else if (CONSTS[lang].split(' ').includes(w)) scope = 'constant.builtin';
      else if (['self', 'this'].includes(w)) scope = 'variable.builtin';
      else if (w === 'Self') scope = 'type.builtin';
      else if (lang === 'rust' && after.startsWith('!')) { push('function.macro', w + '!'); i += w.length + 1; prevWord = w; continue; }
      else if (lang === 'rust' && after.startsWith('::') && /^[a-z]/.test(w)) scope = 'module';
      else if (before === '.') scope = after.startsWith('(') ? 'function.method' : 'property';
      else if (BUILTIN_TYPES.has(w)) scope = 'type.builtin';
      else if (/^[A-Z][A-Z0-9_]+$/.test(w)) scope = 'constant';
      else if (/^[A-Z]/.test(w)) scope = /^\s*[({]/.test(after) && !/^\s*\{\s*$/.test(after) && prevWord !== 'class' ? 'constructor' : 'type';
      else if (/^\s*\(/.test(after)) scope = 'function';
      else if (/^:(?!:)/.test(after)) scope = stack[stack.length - 1] === '{' ? 'property' : 'variable.parameter';
      else scope = 'variable';
      push(scope, w); i += w.length; prevWord = w; continue;
    }
    if ((m = /^(->|=>|==|>=|<=|!=|&&|\|\||\.\.\.|\.\.|\?\?|\+\+|::)/.exec(rest))) {
      push(m[0] === '::' ? 'punctuation.delimiter' : 'operator', m[0]); i += m[0].length; continue;
    }
    const c = line[i];
    if ('([{'.includes(c)) { stack.push(c); push('punctuation.bracket', c); }
    else if (')]}'.includes(c)) { stack.pop(); push('punctuation.bracket', c); }
    else if ('<>'.includes(c)) push(line[i - 1] === ' ' || line[i + 1] === ' ' ? 'operator' : 'punctuation.bracket', c);
    else if (',;.:'.includes(c)) push('punctuation.delimiter', c);
    else if ('=+-*/!?&|%'.includes(c)) push('operator', c);
    else push(null, c);
    i += 1;
  }
  return out;
}
const scopeClass = s => s ? `s-${s.replace(/\./g, '-')}` : '';
function paletteCSS() {
  return ['light', 'dark'].map(t => Object.entries(PALETTE[t]).map(([s, c]) => `.device.${t} .${scopeClass(s)}{color:${c}}`).join('\n')).join('\n');
}

// One line of code as HTML: tokens, optional find hits (a word), the caret and a selection range.
function lineHTML(text, lang, opts = {}) {
  const toks = tokenize(text, lang); let col = 0, html = '';
  for (const [scope, t] of toks) {
    let inner = '';
    for (let k = 0; k < t.length; k++, col++) {
      if (opts.caret === col) inner += '<span class="caret"></span>';
      inner += esc(t[k]);
    }
    let span = scope ? `<span class="${scopeClass(scope)}">${inner}</span>` : inner;
    if (opts.hit && t === opts.hit) { opts.hitIndex = (opts.hitIndex || 0) + 1; span = `<span class="hit${opts.hitIndex === opts.hitNow ? ' now' : ''}">${span}</span>`; }
    html += span;
  }
  if (opts.caret === col) html += '<span class="caret"></span>';
  return html;
}
function editor(file, { first = 1, count = 40, cur, caret, hit, hitNow, lineOffset = 0 } = {}) {
  const s = SAMPLES[file], lines = s.text.split('\n').slice(first - 1, first - 1 + count);
  const opts = { hit, hitNow };
  return `<div class="editor" data-testid="code.editor.text" role="textbox" aria-label="${esc(file)}">${lines.map((l, k) => {
    const n = first + k + lineOffset, isCur = n === cur;
    return `<div class="ln${isCur ? ' cur' : ''}"><span class="g">${n}</span><span class="c">${lineHTML(l, s.lang, Object.assign(opts, { caret: isCur ? caret : undefined }))}</span></div>`;
  }).join('')}</div>`;
}

// ---------- Project data ----------
const PROJECT = { name: 'tidepool', branch: 'main' };
const TREE = [
  [0, 'dir', '.github', { dim: 'hidden' }],
  [0, 'dir', 'apps', { open: 1 }],
  [1, 'dir', 'ios', { open: 1 }],
  [2, 'dir', 'Tidepool', { open: 1 }],
  [3, 'file', 'NoteListView.swift'],
  [3, 'file', 'NoteStore.swift', { active: 1 }],
  [3, 'file', 'SyncClient.swift'],
  [1, 'dir', 'web'],
  [0, 'dir', 'core', { open: 1 }],
  [1, 'dir', 'src', { open: 1 }],
  [2, 'file', 'lib.rs'],
  [2, 'file', 'merge.rs'],
  [2, 'file', 'note.rs'],
  [1, 'file', 'Cargo.toml'],
  [0, 'dir', 'node_modules', { dim: 'ignored' }],
  [0, 'dir', 'target', { dim: 'ignored' }],
  [0, 'file', '.env.example', { dim: 'hidden' }],
  [0, 'file', '.gitignore', { dim: 'hidden' }],
  [0, 'file', 'README.md'],
];
function tree(activeName = 'NoteStore.swift') {
  return `<div class="tree" role="tree" data-testid="code.files.tree">${TREE.map(([d, kind, name, o = {}]) => {
    const active = name === activeName;
    return `<button class="node${o.dim ? ' dim' : ''}${active ? ' active' : ''}" style="--depth:${d}" role="treeitem" data-testid="code.files.row.${esc(name)}" ${kind === 'dir' ? `aria-expanded="${!!o.open}"` : ''}>`
      + `${icon(kind === 'dir' ? (o.open ? 'chevD' : 'chevR') : 'chevR', 'chev' + (kind === 'dir' ? '' : ' none'))}${icon(kind === 'dir' ? 'folder' : 'doc', 'kind')}`
      + `<span class="name">${esc(name)}</span>${o.dim === 'ignored' ? '<span class="note">Ignored</span>' : ''}</button>`;
  }).join('')}</div>`;
}
const STRIPES = [['keyword', 40], ['function', 62], ['string', 74], ['comment', 55], ['type', 46], ['variable', 68]];
const thumb = (seed, theme) => `<span class="thumb" aria-hidden="true">${STRIPES.map(([s, w], k) => `<i style="width:${(w + seed * 13 + k * 7) % 46 + 40}%;background:${PALETTE[theme][STRIPES[(k + seed) % 6][0]]};opacity:.85"></i>`).join('')}</span>`;
function recents(m, unreachable = false) {
  const folder = m.platform === 'ios' ? 'Folder: Sites' : 'Folder: Documents/Sites';
  const rows = [
    ['tidepool', 'On this device', '2 minutes ago', true, 0],
    ['lantern-site', folder, 'Yesterday', false, 1],
    ['advent-2026', 'On this device', 'Monday', true, 2],
  ];
  const row = ([title, where, when, git, seed]) => `<div class="proj"><button class="open" data-testid="code.project.${title}">${thumb(seed, m.theme)}<span class="meta"><strong>${title}</strong><span class="row2"><small>${esc(where)} · ${when}</small>${git ? `<span class="tag">${icon('branch')}Git</span>` : ''}</span></span></button>${circle('More', 'more', `code.project.${title}.more`)}</div>`;
  let html = rows.map(row).join('');
  if (unreachable) {
    const ios = m.platform === 'ios';
    html += `<div class="proj unreachable"><span class="thumb folder" aria-hidden="true">${icon('folder')}</span><span class="meta fix"><strong>${ios ? 'ledger-cli' : 'field-notes'}</strong><small class="warn">${icon('warn', 'sm')}${ios ? 'This folder can’t be reached.' : 'This folder can’t be opened in place.'}</small>`
      + (ios ? action('Reconnect', 'link', 'code.project.ledger-cli.reconnect', 'compact') : action('Copy into Code', 'copy', 'code.project.field-notes.copyIn', 'compact'))
      + `</span>${circle('More', 'more', `code.project.${ios ? 'ledger-cli' : 'field-notes'}.more`)}</div>`;
  }
  return `<div class="list" data-testid="code.library.list">${html}</div>`;
}

// ---------- Device shells ----------
const statusBar = m => m.kind === 'duo' ? '' : `<div class="status" aria-hidden="true"><span>9:41</span><span class="sys"><span>5G</span><span class="bat"></span></span></div>`;
function rail(actions) {
  return `<aside class="rail" aria-label="Side rail"><span class="clock">9:41</span><span class="bat"></span>${actions.join('')}</aside>`;
}
function phone(m, { top = '', body = '', bottom = '', overlay = '', railActions = [] }) {
  const col = `<div class="screen-col">${statusBar(m)}${m.kind === 'duo' ? '<div style="height:12px;flex:none"></div>' : ''}${top}${body}${bottom}<div class="homebar"></div>${overlay}</div>`;
  return `<div class="device ${m.kind} ${m.platform} ${m.theme}${m.ids ? ' show-ids' : ''}" data-device>${col}${m.kind === 'duo' ? rail(railActions) : ''}</div>`;
}
function wideDevice(m, inner) {
  return `<div class="device ${m.kind} wide ${m.platform} ${m.theme}${m.ids ? ' show-ids' : ''}" data-device><div class="screen-col">${statusBar(m)}${inner}<div class="homebar"></div></div></div>`;
}

// ---------- Shared pieces ----------
const isDuo = m => m.kind === 'duo';
function navbar(m, { title, sub = '', leading = [], trailing = [] }) {
  // On the folded Duo the screen's ✕ and top actions move to the side rail; the bar keeps only the title.
  const lead = isDuo(m) ? '' : leading.join('');
  const trail = isDuo(m) ? '' : trailing.join('');
  const pad = n => `<span class="spacer"></span>`.repeat(n);
  const android = m.platform === 'android';
  return `<header class="navbar">${lead}${!android && !isDuo(m) ? pad(Math.max(0, trailing.length - leading.length)) : ''}<div class="title"><strong>${esc(title)}</strong>${sub ? `<small>${sub}</small>` : ''}</div>${!android && !isDuo(m) ? pad(Math.max(0, leading.length - trailing.length)) : ''}${trail}</header>`;
}
const wsClose = circle('Close project', 'x', 'code.workspace.close');
const wsQuick = circle('Go to file', 'quickOpen', 'code.workspace.quickOpen');
const wsMore = circle('More', 'more', 'code.workspace.more');
function wsNav(m) {
  return navbar(m, { title: PROJECT.name, sub: `${icon('branch', 'sm')}${PROJECT.branch}`, leading: [wsClose], trailing: [wsQuick, wsMore] });
}
const wsRail = [wsClose, wsQuick, wsMore];
const PHONE_TABS = [['files', 'Files', 'folder'], ['code', 'Code', 'code'], ['senko', 'Senko', 'mark'], ['git', 'Git', 'branch'], ['run', 'Run', 'play']];
function tabbar(m, active) {
  const android = m.platform === 'android';
  return `<nav class="tabbar" role="tablist" aria-label="Project">${PHONE_TABS.map(([id, label, g]) => `<button role="tab" aria-selected="${id === active}" data-testid="code.tab.${id}" data-goto="ws-${id}">${android ? `<span class="pill">${glyph(g)}</span>` : glyph(g)}<span>${label}</span></button>`).join('')}</nav>`;
}
function fileTabs(m, active = 'NoteStore.swift', { dirty = false, extra = [] } = {}) {
  const tabs = [['NoteStore.swift', false], ['merge.rs', false], ['api.ts', true], ...extra.map(n => [n, false])];
  const list = tabs.some(t => t[0] === active) ? tabs : [[active, false], ...tabs];
  return `<div class="tabs" role="tablist" data-testid="code.tabs">${list.map(([name, preview]) => {
    const sel = name === active;
    return `<div class="tab${preview ? ' preview' : ''}" role="tab" aria-selected="${sel}">`
      + `<button class="tabname" data-testid="code.tabs.tab.${esc(name)}" style="border:0;background:none;display:flex;align-items:center;gap:6px;height:100%;min-height:var(--hit);padding:0;font:inherit;color:inherit">${icon('doc', 'sm')}<span class="name">${esc(name)}</span>${sel && dirty ? '<span class="dot" aria-label="Edited"></span>' : ''}</button>`
      + (sel ? `<button class="tabclose" aria-label="Close ${esc(name)}" data-testid="code.tabs.close" style="border:0;background:none;width:var(--hit);height:var(--hit);display:inline-flex;align-items:center;justify-content:center;color:var(--muted)">${icon('x', 'sm')}</button>` : '<span class="pad"></span>')
      + '</div>';
  }).join('')}</div>`;
}
function crumbs(path) {
  const parts = path.split('/');
  return `<nav class="crumbs" aria-label="Path" data-testid="code.breadcrumb">${parts.map((p, k) => `${k ? icon('chevR', 'sep') : ''}<button data-testid="code.breadcrumb.${k}">${k === parts.length - 1 ? icon('doc', 'sm') : icon('folder', 'sm')}<span>${esc(p)}</span></button>`).join('')}</nav>`;
}
function statusLine({ lang, pos, state = 'Saved', ro = false, extra = '' }) {
  return `<footer class="statusline" data-testid="code.editor.status"><span>${esc(lang)}</span><span>${esc(pos)}</span>${ro ? `<span class="ro">${icon('lock')}Read-only</span>` : ''}${extra}<span class="end">${esc(state)}</span></footer>`;
}
function banner({ ic = 'info', title, detail = '', acts = '', stack = false, id }) {
  return `<div class="banner${stack ? ' stack' : ''}" role="status" data-testid="${id}">${glyph(ic)}<div class="txt"><b>${esc(title)}</b>${detail ? `<small>${esc(detail)}</small>` : ''}</div>${acts ? `<div class="acts">${acts}</div>` : ''}</div>`;
}
function emptyState({ g, title, text, acts = '', extra = '', id }) {
  return `<div class="empty" data-testid="${id}">${g === 'mark' ? mark('lg') : icon(g, 'lg')}<h3>${esc(title)}</h3><p>${esc(text)}</p>${extra}${acts ? `<div class="actions">${acts}</div>` : ''}</div>`;
}
function keyboard(m) {
  const rows = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'];
  return `<div class="keyboard" aria-hidden="true">
    <div class="r">${[...rows[0]].map(c => `<span class="k">${c}</span>`).join('')}</div>
    <div class="r" style="padding:0 20px">${[...rows[1]].map(c => `<span class="k">${c}</span>`).join('')}</div>
    <div class="r"><span class="k fn">⇧</span>${[...rows[2]].map(c => `<span class="k">${c}</span>`).join('')}<span class="k fn">⌫</span></div>
    <div class="r"><span class="k fn">123</span><span class="k fn">${m.platform === 'ios' ? '☺' : ','}</span><span class="k space">space</span><span class="k fn ret">return</span></div></div>`;
}
// Keyboard bar contents, in the order keyboard-bar.json will use (Task 9). Go to definition is a Phase 5 key.
const KEYBAR = [
  ['tab', 'Tab', 'tab'], ['braceL', 'Open brace', 'braceOpen'], ['braceR', 'Close brace', 'braceClose'],
  ['parenL', 'Open parenthesis', 'parenOpen'], ['parenR', 'Close parenthesis', 'parenClose'],
  ['brackL', 'Open bracket', 'bracketOpen'], ['brackR', 'Close bracket', 'bracketClose'], ['quote', 'Quote', 'quote'],
  ['semicolon', 'Semicolon', 'semicolon'], ['arrowL', 'Left', 'left'], ['arrowR', 'Right', 'right'], ['arrowU', 'Up', 'up'],
  ['arrowD', 'Down', 'down'], ['undo', 'Undo', 'undo'], ['redo', 'Redo', 'redo'], ['search', 'Find', 'find'],
];
function keybar() {
  const keys = KEYBAR.map(([g, label, id], k) => `${k === 9 || k === 13 ? '<span class="div"></span>' : ''}<button class="key" aria-label="${label}" data-testid="code.keys.${id}">${icon(g)}</button>`).join('');
  return `<div class="kbar" data-testid="code.keys"><div class="keys">${keys}</div><div class="pin"><button class="key" aria-label="Hide keyboard" data-testid="code.keys.hideKeyboard">${icon('hideKeyboard')}</button></div></div>`;
}

// ---------- Library ----------
const MODES = [['videos', 'Videos', 'play'], ['images', 'Images', 'folder'], ['code', 'Code', 'code'], ['terminal', 'Terminal', 'terminal']];
const MODE_ICONS = { videos: '<rect x="3" y="5" width="18" height="14" rx="2.5"/><path d="m10 9.5 4.5 2.5-4.5 2.5z"/>', images: '<rect x="3" y="4.5" width="18" height="15" rx="2.5"/><circle cx="8.5" cy="9.5" r="1.6"/><path d="m3.5 17 5-5 4 4 2.5-2.5 5.5 5"/>' };
function modes() {
  return `<div class="modes" role="group" aria-label="Production">${MODES.map(([id, label, g]) => `<button aria-pressed="${id === 'code'}" data-testid="production.tab.${id}">${MODE_ICONS[id] ? `<svg class="icon" viewBox="0 0 24 24" aria-hidden="true">${MODE_ICONS[id]}</svg>` : icon(g)}<span>${label}</span></button>`).join('')}</div>`;
}
const libClose = circle('Close', 'x', 'production.close');
const libAdd = circle('New or open project', 'plus', 'code.library.add');
function library(m, variant) {
  let body;
  if (variant === 'empty') body = emptyState({ g: 'code', id: 'code.empty', title: 'No projects yet', text: 'Start a new project, clone one from a web address, or open a folder you already have.',
    acts: action('New project', 'plus', 'code.empty.new', 'primary') + action('Clone from URL', 'download', 'code.empty.clone') + action('Open folder', 'folderOpen', 'code.empty.open') });
  else if (variant === 'loading') body = `<div class="loading" role="status" data-testid="code.library.loading"><span class="spinner"></span>Loading projects…</div>`;
  else body = `<p class="section-title">RECENT</p>${recents(m, variant === 'unreachable')}`;
  const wide = !['phone', 'duo'].includes(m.kind);
  const inner = `${navbar(m, { title: 'Code', leading: [libClose], trailing: [libAdd] })}${modes()}<div class="scroll">${body}</div>`;
  return wide ? `<div style="flex:1;min-height:0;display:flex;flex-direction:column;width:100%;max-width:680px;margin:0 auto">${inner}</div>` : inner;
}
function addMenu(m) {
  const pos = m.platform === 'android' ? 'right:12px;top:96px' : 'right:14px;top:100px';
  return `<div class="scrim" style="background:transparent"></div><div class="menu" role="menu" style="${pos}" data-testid="code.library.addMenu">`
    + [['New project', 'newFolder', 'code.library.new'], ['Clone from URL', 'download', 'code.library.clone'], ['Open folder', 'folderOpen', 'code.library.open']]
      .map(([l, g, id]) => `<button role="menuitem" data-testid="${id}"><span>${l}</span>${icon(g)}</button>`).join('') + '</div>';
}

// ---------- New and clone sheets ----------
const CLONE_URL = 'https://github.com/tidepool-notes/harbor.git';
const FAILURES = {
  network: ['wifiOff', 'Connection lost', 'The download stopped before it finished. Check your connection and try again.'],
  authRequired: ['key', 'Sign-in needed', 'This repository is private or needs a sign-in. Private repositories arrive with GitHub support.'],
  notFound: ['question', 'Repository not found', 'Nothing was found at that address. Check the owner and the name.'],
  tls: ['shield', 'Secure connection failed', 'The server’s certificate couldn’t be verified, so the clone stopped.'],
  unsupportedUrl: ['link', 'Address not supported', 'Use an https:// address without a user name or password in it.'],
  tooLarge: ['scale', 'Too large to clone', 'This repository is larger than 2 GB, more than Code can clone on this device.'],
  nameTaken: ['copy', 'Name already used', 'A project named harbor already exists. Choose another name.'],
  cancelled: ['stop', 'Clone cancelled', 'You stopped the clone.'],
  io: ['disk', 'Couldn’t save the project', 'This device is out of space or refused the write.'],
};
const sheetClose = (id, label = 'Close') => circle(label, 'x', id);
function sheet(m, { title, closeId, body, foot = '', withKeyboard = false, form = false }) {
  return `<div class="scrim"></div><section class="sheet${form ? ' form' : ''}" role="dialog" aria-label="${esc(title)}"><div class="grab"></div><div class="head"><h3>${esc(title)}</h3>${sheetClose(closeId)}</div><div class="body">${body}</div>${foot ? `<div class="foot">${foot}</div>` : ''}${withKeyboard ? keyboard(m) : ''}</section>`;
}
function newSheet(m) {
  return sheet(m, { title: 'New project', closeId: 'code.create.close', withKeyboard: true,
    body: `<label class="field"><span>Name</span><span class="input focus"><span class="val" data-testid="code.create.name">weekend-planner<span class="caret"></span></span></span></label><p class="hint">Saved in Code on this device. You’ll also find it in Files.</p>`,
    foot: action('Create project', 'plus', 'code.create.confirm', 'primary') });
}
function cloneSheet(m, state, failure, form = false) {
  const busy = state === 'progress';
  const fields = `<label class="field"><span>Repository address</span><span class="input"><span class="val mono" data-testid="code.clone.url">${esc(CLONE_URL)}</span></span></label>`
    + `<label class="field"><span>Project name</span><span class="input"><span class="val" data-testid="code.clone.name">harbor</span></span></label>`;
  let status = '', foot;
  if (state === 'idle') {
    status = `<div class="notice calm">${icon('info')}<span>Copies the last 50 commits of the default branch. Public repositories only for now.</span></div>`;
    foot = action('Clone', 'download', 'code.clone.start', 'primary');
  } else if (busy) {
    status = `<div class="field" data-testid="code.clone.progress" role="progressbar" aria-valuenow="31"><span>Receiving objects · 1,204 of 3,880 · 18.4 MB</span><div class="progress"><i style="width:31%"></i></div></div>`
      + `<ol class="steps"><li class="done"><span class="dot">${icon('check')}</span>Connected</li><li class="now"><span class="dot"></span>Receiving objects</li><li><span class="dot"></span>Resolving changes</li><li><span class="dot"></span>Checking out files</li></ol>`;
    foot = action('Cancel clone', 'x', 'code.clone.cancel');
  } else {
    const [g, t, s] = FAILURES[failure];
    status = `<div class="notice${failure === 'cancelled' ? ' calm' : ''}" role="alert" data-testid="code.clone.failure.${failure}">${icon(g)}<span><strong>${esc(t)}</strong>${esc(s)} Nothing was kept.</span></div>`;
    foot = failure === 'cancelled' ? action('Clone', 'download', 'code.clone.start', 'primary') : action('Try again', 'refresh', 'code.clone.retry', 'primary');
  }
  return sheet(m, { title: 'Clone from URL', closeId: 'code.clone.close', body: fields + status, foot, form });
}

// ---------- Workspace bodies (shared by phone tabs and wide panes) ----------
const codeStatus = () => statusLine({ lang: 'Swift', pos: 'Ln 19, Col 22', state: 'Saved' });
function codeColumn(m, { file = 'NoteStore.swift', path = 'apps/ios/Tidepool/NoteStore.swift', count = 40, cur = 19, caret = 21, lang = 'Swift' } = {}) {
  return fileTabs(m, file) + crumbs(path) + editor(file, { count, cur, caret }) + statusLine({ lang, pos: `Ln ${cur}, Col ${caret + 1}` });
}
function filesBody(m) {
  return `<div class="toolrow">${action('Search', 'search', 'code.files.search', 'compact')}${action('New file', 'newFile', 'code.files.newFile', 'compact')}${action('New folder', 'newFolder', 'code.files.newFolder', 'compact')}</div><div class="scroll">${tree()}</div>`;
}
const senkoEmpty = (withAction) => emptyState({ g: 'mark', id: 'code.senko.empty', title: 'Senko for projects arrives soon',
  text: 'Soon you can ask Senko to read, change and run this project. For now, edit files by hand in Code.',
  acts: withAction ? action('Browse files', 'folder', 'code.senko.browseFiles', 'primary') : '' });
const gitEmpty = () => emptyState({ g: 'branch', id: 'code.git.empty', title: 'Git arrives soon', text: 'Changes, commits, branches and pull requests come in a later update.',
  extra: `<span class="branch" data-testid="code.git.branch">${icon('branch', 'sm')}main</span>` });
const runEmpty = () => emptyState({ g: 'play', id: 'code.run.empty', title: 'Run arrives soon', text: 'Saved run commands and build machines come in a later update. Terminal works today.',
  acts: action('Open Terminal', 'terminal', 'code.run.openTerminal', 'primary') });
function searchBody(m, { replace = '', compact = false } = {}) {
  const results = [
    ['api.ts', 'apps/web/src', [[6, 'export async function fetchNotes(token: string): Promise<Note[]> {']]],
    ['main.ts', 'apps/web/src', [[3, 'import { fetchNotes } from "./api";'], [14, 'const notes = await fetchNotes(session.token);']]],
    ['notes.test.ts', 'apps/web/src', [[9, 'vi.mocked(fetchNotes).mockResolvedValue([]);']]],
  ];
  const opts = { hit: 'fetchNotes' };
  return `<div class="find" style="border:0;padding:4px 12px 4px">
      <span class="input focus"><span class="val" data-testid="code.search.query">fetchNotes</span>${icon('search')}</span>
      <span class="input"><span class="val ${replace ? '' : 'ph'}" data-testid="code.search.replace">${replace || 'Replace with'}</span>${icon('replace')}</span>
      <div class="opts" style="${compact ? 'flex-wrap:wrap' : ''}">${chip('Regex', 'regex', 'code.search.regex')}${chip('Match case', 'matchCase', 'code.search.case', true)}${chip('Whole word', 'wholeWord', 'code.search.word')}${chip('Files', 'filter', 'code.search.globs')}</div></div>
    <div class="summary" data-testid="code.search.summary"><b>4 results</b> in 3 files</div>
    <div class="scroll"><div class="sresults" data-testid="code.search.results">${results.map(([name, path, hits]) => `<button class="sfile" data-testid="code.search.file.${name}">${icon('chevD', 'sm')}${icon('doc', 'sm')}<span class="name">${name}</span><span class="path">${path}</span><span class="n">${hits.length}</span></button>`
      + hits.map(([n, t]) => `<button class="smatch" data-row data-testid="code.search.match"><span class="no">${n}</span><span class="code">${lineHTML(t.trim(), 'ts', opts)}</span></button>`).join('')).join('')}</div></div>`;
}
function replaceBody(m) {
  const files = [
    ['api.ts', 'apps/web/src', true, [[6, 'export async function fetchNotes(token: string): Promise<Note[]> {']]],
    ['main.ts', 'apps/web/src', true, [[3, 'import { fetchNotes } from "./api";'], [14, 'const notes = await fetchNotes(session.token);']]],
    ['notes.test.ts', 'apps/web/src', false, [[9, 'vi.mocked(fetchNotes).mockResolvedValue([]);']]],
  ];
  const marked = (t, word) => lineHTML(t, 'ts').replace(new RegExp(`(<span class="s-[a-z-]+">)?${word}(</span>)?`), `<mark>$&</mark>`);
  return `<div class="summary"><span>Replace <b style="font-family:var(--mono)">fetchNotes</b> with <b style="font-family:var(--mono)">loadNotes</b> · 3 of 4 in 2 files</span></div>
    <div class="scroll" data-testid="code.replace.preview">${files.map(([name, path, on, lines]) => `<section class="rfile${on ? '' : ' off'}"><div class="head"><button class="check" role="checkbox" aria-checked="${on}" aria-label="Include ${name}" data-testid="code.replace.include.${name}"><span class="box">${on ? icon('check') : ''}</span></button><span class="name">${name}</span>&nbsp;<span class="path">${path}</span></div><div class="diff">${lines.map(([n, t]) => `<div class="d minus"><span class="no">${n}</span><span class="sg"></span><span class="code">${marked(t, 'fetchNotes')}</span></div><div class="d plus"><span class="no">${n}</span><span class="sg"></span><span class="code">${marked(t.replace('fetchNotes', 'loadNotes'), 'loadNotes')}</span></div>`).join('')}</div></section>`).join('')}</div>
    <div class="footbar">${action('Cancel', 'x', 'code.replace.cancel')}${action('Replace in 2 files', 'replace', 'code.replace.apply', 'primary')}</div>`;
}
function quickOpenResults() {
  const rows = [
    ['NoteStore.swift', 'apps/ios/Tidepool', [0, 4, 5, 6]],
    ['NoteStoreTests.swift', 'apps/ios/TidepoolTests', [0, 4, 5, 6]],
    ['store.ts', 'apps/web/src/notes', [], 'notes/store.ts', [0, 4, 7, 8]],
  ];
  return `<div class="qo-results" role="listbox" data-testid="code.quickOpen.results">${rows.map(([name, path, hits, full, fullHits], k) => {
    const label = full ? [...full].map((c, i) => fullHits.includes(i) ? `<em>${esc(c)}</em>` : esc(c)).join('') : [...name].map((c, i) => hits.includes(i) ? `<em>${esc(c)}</em>` : esc(c)).join('');
    return `<button class="qo-row${k === 0 ? ' sel' : ''}" role="option" aria-selected="${k === 0}" data-testid="code.quickOpen.result">${icon('doc')}<span class="t"><b>${label}</b><small>${esc(full ? 'apps/web/src' : path)}</small></span></button>`;
  }).join('')}</div>`;
}

// ---------- Phone screens ----------
function phoneScreen(m) {
  const s = m.screen;
  const libRail = [libClose, libAdd];
  if (s.startsWith('library') || s === 'add-menu' || s === 'new-project' || s.startsWith('clone')) {
    const variant = s === 'library-empty' ? 'empty' : s === 'library-loading' ? 'loading' : s === 'library-unreachable' ? 'unreachable' : '';
    let overlay = '';
    if (s === 'add-menu') overlay = addMenu(m);
    if (s === 'new-project') overlay = newSheet(m);
    if (s === 'clone') overlay = cloneSheet(m, 'idle');
    if (s === 'clone-progress') overlay = cloneSheet(m, 'progress');
    if (s === 'clone-failed') overlay = cloneSheet(m, 'failed', m.failure || 'authRequired');
    return phone(m, { body: library(m, variant), overlay, railActions: libRail });
  }
  const ws = (body, active, extra = {}) => phone(m, Object.assign({ top: wsNav(m), body, bottom: tabbar(m, active), railActions: wsRail }, extra));
  switch (s) {
    case 'ws-senko': return ws(`<div class="scroll">${senkoEmpty(true)}</div>`, 'senko');
    case 'ws-files': return ws(filesBody(m), 'files');
    case 'file-actions': return ws(filesBody(m), 'files', { overlay: `<div class="scrim"></div><div class="menu" role="menu" style="left:40px;top:${m.platform === 'android' ? 500 : 470}px" data-testid="code.files.menu">`
      + [['New file', 'newFile', 'newFile'], ['New folder', 'newFolder', 'newFolder'], ['Rename', 'pencil', 'rename'], ['Move', 'move', 'move'], ['Delete', 'trash', 'delete']]
        .map(([l, g, id]) => `<button role="menuitem" data-testid="code.files.${id}"${id === 'delete' ? ' style="color:var(--error)"' : ''}><span>${l}</span>${icon(g)}</button>`).join('') + '</div>' });
    case 'ws-code': return ws(codeColumn(m, { count: 30 }), 'code');
    case 'ws-keyboard': return phone(m, { top: wsNav(m), railActions: wsRail,
      body: fileTabs(m, 'NoteStore.swift', { dirty: true }) + editor('NoteStore.swift', { first: 11, count: 14, cur: 19, caret: 21 }), bottom: statusLine({ lang: 'Swift', pos: 'Ln 19, Col 22', state: 'Edited' }) + keybar() + keyboard(m) });
    case 'ws-readonly': return ws(fileTabs(m, 'sync-trace.log') + crumbs('logs/sync-trace.log')
      + banner({ ic: 'lock', id: 'code.editor.readOnly', title: 'Read-only: larger than 16 MiB', detail: 'sync-trace.log is 23.4 MiB. Find and copy still work.' })
      + editor('sync-trace.log', { count: 30, cur: 1, caret: 0 }) + statusLine({ lang: 'Plain text', pos: 'Ln 1, Col 1', ro: true, state: '23.4 MiB' }), 'code');
    case 'ws-binary': return ws(fileTabs(m, 'app-icon.png') + crumbs('apps/ios/Tidepool/app-icon.png') + `<div class="scroll" style="background:var(--editor)">${emptyState({ g: 'binary', id: 'code.editor.binary', title: 'This file isn’t text', text: 'app-icon.png is a binary file (184 KB). Code opens text files only.', acts: action('Close tab', 'x', 'code.editor.binary.close') })}</div>` + statusLine({ lang: 'Binary', pos: '184 KB', state: '' }), 'code');
    case 'ws-toolarge': return ws(fileTabs(m, 'notes-dump.json') + crumbs('core/fixtures/notes-dump.json') + `<div class="scroll" style="background:var(--editor)">${emptyState({ g: 'scale', id: 'code.editor.tooLarge', title: 'Too large to open', text: 'notes-dump.json is 88.2 MiB. Code opens files up to 64 MiB. Terminal can work with larger ones.', acts: action('Open Terminal', 'terminal', 'code.editor.tooLarge.terminal', 'primary') + action('Close tab', 'x', 'code.editor.tooLarge.close') })}</div>` + statusLine({ lang: 'JSON', pos: '88.2 MiB', state: '' }), 'code');
    case 'ws-diskchanged': return ws(fileTabs(m, 'NoteStore.swift', { dirty: true }) + crumbs('apps/ios/Tidepool/NoteStore.swift')
      + banner({ ic: 'refresh', id: 'code.editor.diskChanged', stack: true, title: 'NoteStore.swift changed on disk', detail: 'Your edits aren’t saved yet. Choose which version to keep.',
        acts: action('Reload', 'refresh', 'code.editor.reload', 'compact') + action('Keep mine', 'check', 'code.editor.keepMine', 'compact') })
      + editor('NoteStore.swift', { count: 26, cur: 19, caret: 21 }) + statusLine({ lang: 'Swift', pos: 'Ln 19, Col 22', state: 'Not saved' }), 'code');
    case 'quick-open': return phone(m, { top: wsNav(m), body: codeColumn(m, { count: 30 }), bottom: tabbar(m, 'code'), railActions: wsRail,
      overlay: sheet(m, { title: 'Go to file', closeId: 'code.quickOpen.close', withKeyboard: true,
        body: `<span class="input focus"><span class="val" data-testid="code.quickOpen.field">nsto<span class="caret"></span></span>${icon('search')}</span><div style="margin:0 -20px">${quickOpenResults()}</div>` }) });
    case 'find': return ws(fileTabs(m, 'NoteStore.swift') + `<div class="find" data-testid="code.find">
        <div class="r"><span class="input focus"><span class="val" data-testid="code.find.query">saveTask</span><span class="count" data-testid="code.find.count">2 of 3</span></span>${circle('Previous match', 'chevU', 'code.find.previous')}${circle('Next match', 'chevD', 'code.find.next')}${circle('Close find', 'x', 'code.find.close')}</div>
        <div class="r" style="gap:6px"><span class="input"><span class="val" data-testid="code.find.replace">pendingSave</span></span>${action('Replace', 'replace', 'code.find.replaceOne', 'compact')}${action('All', 'replaceAll', 'code.find.replaceAll', 'compact')}</div>
        <div class="opts">${chip('Match case', 'matchCase', 'code.find.case', true)}${chip('Whole word', 'wholeWord', 'code.find.word')}${chip('Regex', 'regex', 'code.find.regex')}</div></div>`
      + editor('NoteStore.swift', { first: 6, count: 24, cur: 23, caret: 8, hit: 'saveTask', hitNow: 2 }) + statusLine({ lang: 'Swift', pos: 'Ln 23, Col 9' }), 'code');
    case 'search': return phone(m, { top: navbar(m, { title: 'Search', sub: 'tidepool', leading: [circle('Close search', 'x', 'code.search.close')], trailing: [] }), body: searchBody(m), bottom: tabbar(m, 'files'), railActions: [circle('Close search', 'x', 'code.search.close')] });
    case 'replace-preview': return phone(m, { top: navbar(m, { title: 'Replace preview', sub: 'tidepool', leading: [circle('Back to results', 'chevL', 'code.replace.back')], trailing: [] }), body: replaceBody(m), railActions: [circle('Back to results', 'chevL', 'code.replace.back')] });
    case 'ws-git': return ws(`<div class="scroll">${gitEmpty()}</div>`, 'git');
    case 'ws-run': return ws(`<div class="scroll">${runEmpty()}</div>`, 'run');
  }
  return phone(m, { body: `<p style="padding:24px">Unknown screen ${esc(s)}</p>` });
}

// ---------- Wide screens (iPad, unfolded Duo, Android tablet) ----------
function wideTop(m) {
  const mod = m.platform === 'ios' ? '⌘' : 'Ctrl+';
  return `<header class="wide-top">${wsClose}<div class="title"><strong>${PROJECT.name}</strong><small>${icon('branch', 'sm')}${PROJECT.branch}</small></div><span class="grow"></span>`
    + `${action('Go to file', 'quickOpen', 'code.workspace.quickOpen', 'compact')}${action('Search', 'search', 'code.workspace.search', 'compact')}${wsMore}</header>`;
}
const MIDTABS = [['code', 'Code', 'code'], ['git', 'Git', 'branch'], ['run', 'Run', 'play']];
const midTabs = active => `<div class="midtabs" role="tablist">${MIDTABS.map(([id, l, g]) => `<button role="tab" aria-selected="${id === active}" data-testid="code.pane.${id}">${icon(g)}<span>${l}</span></button>`).join('')}</div>`;
function widths(m) {
  const content = { ipad: 1180, duoOpen: 951, tablet: 1280 }[m.kind];
  return { senko: Math.max(320, Math.round(content / 3)) };
}
const filesPane = (file) => `<section class="pane files" aria-label="Files"><div class="pane-head"><h3>${icon('folder', 'sm')}Files</h3>${circle('New file', 'newFile', 'code.files.newFile')}${circle('Hide files', 'sidebar', 'code.files.collapse')}</div><div class="scroll">${tree(file)}</div></section>`;
const collapsedFiles = () => `<section class="collapsed" aria-label="Files, hidden">${circle('Show files', 'sidebar', 'code.files.expand')}${circle('New file', 'newFile', 'code.files.newFile')}</section>`;
const senkoPane = m => `<section class="pane senko" style="width:${widths(m).senko}px" aria-label="Senko"><div class="pane-head"><h3>${mark()}Senko</h3></div><div class="scroll">${senkoEmpty(false)}</div></section>`;
const termSlot = m => `<div class="termslot" data-testid="code.terminal.slot">${icon('terminal')}<span>Terminal</span><span class="grow"></span>${action('Open Terminal', 'terminal', 'code.terminal.open', 'compact')}</div>`;
function wideScreen(m) {
  const s = m.screen;
  if (s === 'library' || s === 'clone') {
    const inner = library(m, '') + (s === 'clone' ? cloneSheet(m, 'idle', null, true) : '');
    return wideDevice(m, `<div style="flex:1;min-height:0;display:flex;flex-direction:column;position:relative">${inner}</div>`);
  }
  const sample = m.kind === 'ipad' ? ['merge.rs', 'core/src/merge.rs', 'Rust', 5, 12] : m.kind === 'tablet' ? ['api.ts', 'apps/web/src/api.ts', 'TypeScript', 6, 33] : ['NoteStore.swift', 'apps/ios/Tidepool/NoteStore.swift', 'Swift', 19, 21];
  const [file, path, lang, cur, caret] = sample;
  const code = fileTabs(m, file) + crumbs(path) + editor(file, { count: 40, cur, caret }) + statusLine({ lang, pos: `Ln ${cur}, Col ${caret + 1}` });
  let left = filesPane(file), mid, overlay = '';
  if (s === 'wide-files-collapsed') left = collapsedFiles();
  if (s === 'wide-git') mid = midTabs('git') + `<div class="scroll" style="background:var(--paper)">${gitEmpty()}</div>`;
  else if (s === 'wide-replace') mid = `<div class="pane-head"><h3>${icon('replace', 'sm')}Replace preview</h3>${circle('Close preview', 'x', 'code.replace.back')}</div>` + replaceBody(m);
  else mid = midTabs('code') + code + termSlot(m);
  if (s === 'wide-search' || s === 'wide-replace') left = `<section class="pane files" style="width:340px" aria-label="Search"><div class="pane-head"><h3>${icon('search', 'sm')}Search</h3>${circle('Close search', 'x', 'code.search.close')}</div>${searchBody(m, { replace: s === 'wide-replace' ? 'loadNotes' : '', compact: true })}</section>`;
  if (s === 'wide-quickopen') overlay = `<div class="scrim"></div><div class="qo-panel" role="dialog" aria-label="Go to file"><span class="input focus"><span class="val" data-testid="code.quickOpen.field">nsto<span class="caret"></span></span><span class="kbdhint">${m.platform === 'ios' ? '⌘P' : 'Ctrl+P'}</span></span>${quickOpenResults()}</div>`;
  return wideDevice(m, wideTop(m) + `<div class="panes">${left}<div class="divider" role="separator" aria-label="Resize"></div><section class="pane mid">${mid}</section><div class="divider" role="separator" aria-label="Resize"></div>${senkoPane(m)}${overlay}</div>`);
}

// ---------- Palette review ----------
function lum(h) { const v = [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255).map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4); return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]; }
const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
function paletteScreen() {
  const rows = Object.keys(PALETTE.light).map(scope => {
    const cell = t => `<td class="sample" style="background:${EDITOR_BG[t].editor};color:${PALETTE[t][scope]}">${esc(scope)}</td><td><span class="sw" style="background:${PALETTE[t][scope]}"></span>${PALETTE[t][scope]}</td><td>${ratio(PALETTE[t][scope], EDITOR_BG[t].editor).toFixed(2)}</td><td>${ratio(PALETTE[t][scope], EDITOR_BG[t].curline).toFixed(2)}</td>`;
    return `<tr>${cell('light')}${cell('dark')}</tr>`;
  }).join('');
  return `<div class="palette" data-device><h2>Syntax palette</h2><p>Every Phase 1 scope, light and dark. Contrast against the editor background (${EDITOR_BG.light.editor} / ${EDITOR_BG.dark.editor}) and the current-line tint (${EDITOR_BG.light.curline} / ${EDITOR_BG.dark.curline}). Minimum 4.5:1.</p>
    <table><thead><tr><th>Light</th><th>Hex</th><th>Editor</th><th>Line</th><th>Dark</th><th>Hex</th><th>Editor</th><th>Line</th></tr></thead><tbody>${rows}</tbody></table></div>`;
}

// ---------- Screen catalog ----------
// [id, label, note, kinds]. phone = iOS and Android phones; duo = folded iPhone Duo; wide kinds per platform.
const STATES = [
  ['library', 'Library · recents', 'Production › Code. Rows reuse the Images library: thumbnail, title, where it lives, when, a Git badge.', ['phone', 'duo', 'ipad', 'tablet']],
  ['library-empty', 'Library · empty', 'SuiteEmptyState with the three ways in, each an icon and label.', ['phone']],
  ['library-loading', 'Library · loading', 'A plain spinner while recents load; no skeleton dashboard.', ['phone']],
  ['library-unreachable', 'Library · unreachable folder', 'iOS: a stale bookmark asks to Reconnect. Android: a folder with no path offers Copy into Code.', ['phone']],
  ['add-menu', 'Library · + menu', 'New project, Clone from URL, Open folder. Open folder goes to the system picker.', ['phone']],
  ['new-project', 'New project', 'A name, then Create. The project is a folder under Code, visible in Files.', ['phone']],
  ['clone', 'Clone from URL', 'Name is prefilled from the address. Shallow: the last 50 commits.', ['phone', 'ipad']],
  ['clone-progress', 'Clone · progress', 'Real phases from CloneState; Cancel removes the partial folder.', ['phone']],
  ['clone-failed', 'Clone · failed', 'One sentence per failure, never the address. See the failure sheet for all nine.', ['phone']],
  ['ws-senko', 'Senko tab (empty)', 'A project opens here. Phase 3 replaces this with the project chat.', ['phone', 'duo']],
  ['ws-files', 'Files tab', 'Gitignore-aware tree; ignored entries say so, hidden files are dimmed.', ['phone', 'duo']],
  ['file-actions', 'Files · row menu', 'Hold a row: New file, New folder, Rename, Move, Delete (asks).', ['phone']],
  ['ws-code', 'Code tab · editor', 'Tab strip, breadcrumb, highlighted code, status line with language and position.', ['phone', 'duo']],
  ['ws-keyboard', 'Code · keyboard bar', 'The bar sits above the system keyboard. Every key is an icon with a spoken label.', ['phone']],
  ['ws-readonly', 'Code · read-only', 'Files over 16 MiB open read-only with an EditorBanner and a lock in the status line.', ['phone']],
  ['ws-binary', 'Code · binary file', 'No editor for binary files: a SuiteEmptyState in the editor area.', ['phone']],
  ['ws-toolarge', 'Code · over 64 MiB', 'Refused, with Terminal as the way to work with it.', ['phone']],
  ['ws-diskchanged', 'Code · changed on disk', 'A dirty tab never reloads silently: Reload or Keep mine.', ['phone']],
  ['quick-open', 'Quick open', 'Fuzzy file search; matched letters in ember with an underline.', ['phone']],
  ['find', 'Find and replace in file', 'Live matches, step through them, replace one or all as one undo step.', ['phone']],
  ['search', 'Project search', 'Opened from Files. Options are icon-and-label toggles.', ['phone', 'duo']],
  ['replace-preview', 'Replace preview', 'Before and after per file, each with its own checkbox. Changed files are skipped.', ['phone']],
  ['ws-git', 'Git tab (empty)', 'Shows the current branch read from .git/HEAD. Phase 4 fills it.', ['phone']],
  ['ws-run', 'Run tab (empty)', 'Open Terminal works today. Phase 4 fills it.', ['phone']],
  ['wide-code', 'Three panes', 'Files | editor with the terminal slot collapsed | Senko at max(320, width / 3).', ['ipad', 'duoOpen', 'tablet']],
  ['wide-files-collapsed', 'Three panes · Files hidden', 'Files collapses to a narrow strip; the editor takes the room.', ['ipad', 'duoOpen', 'tablet']],
  ['wide-git', 'Git panel (empty)', 'Git and Run open as panels in the middle column.', ['ipad', 'tablet']],
  ['wide-search', 'Project search pane', 'Search replaces the Files pane until closed.', ['ipad', 'duoOpen', 'tablet']],
  ['wide-replace', 'Replace preview pane', 'The preview takes the middle column until Replace or Cancel.', ['ipad', 'tablet']],
  ['wide-quickopen', 'Quick open', 'A centred panel; ⌘P / Ctrl+P with a hardware keyboard.', ['ipad', 'duoOpen', 'tablet']],
];
const KIND_LABEL = { phone: 'Phone', duo: 'iPhone Duo, folded', ipad: 'iPad', duoOpen: 'iPhone Duo, unfolded', tablet: 'Android tablet' };
function renderOne(m) {
  if (m.screen === 'palette') return paletteScreen();
  return ['phone', 'duo'].includes(m.kind) ? phoneScreen(m) : wideScreen(m);
}

// ---------- Page ----------
const params = new URLSearchParams(location.search);
const style = document.createElement('style'); style.textContent = paletteCSS(); document.head.append(style);
const board = document.querySelector('#board');
function model(over = {}) {
  return Object.assign({ theme: params.get('theme') || 'light', platform: params.get('platform') || 'ios', kind: params.get('kind') || 'phone', failure: params.get('failure') || '', ids: params.get('ids') === '1' }, over);
}
function bindGoto(root, m) {
  root.querySelectorAll('[data-goto]').forEach(b => b.addEventListener('click', () => {
    const next = b.dataset.goto, study = b.closest('.study');
    study.querySelector('.devwrap').innerHTML = renderOne(Object.assign({}, m, { screen: next }));
    bindGoto(study, m);
  }));
}
if (params.get('screen')) {
  document.body.classList.add('single');
  const m = model({ screen: params.get('screen') });
  board.innerHTML = `<article class="study"><div class="devwrap">${renderOne(m)}</div></article>`;
} else {
  const m = model();
  const controls = document.querySelector('#controls');
  controls.innerHTML = `<label>Device<select id="kind">${Object.entries(KIND_LABEL).map(([k, l]) => `<option value="${k}" ${k === m.kind ? 'selected' : ''}>${l}</option>`).join('')}</select></label>`
    + `<label>Platform<select id="platform"><option value="ios">iOS</option><option value="android" ${m.platform === 'android' ? 'selected' : ''}>Android</option></select></label>`
    + `<label>Theme<select id="theme"><option value="light">Light</option><option value="dark" ${m.theme === 'dark' ? 'selected' : ''}>Dark</option></select></label>`
    + `<label><input type="checkbox" id="ids" ${m.ids ? 'checked' : ''}> Test ids</label><a class="page-toggle" href="?screen=palette">Palette</a>`;
  controls.querySelectorAll('select,input').forEach(el => el.addEventListener('change', () => {
    const q = new URLSearchParams({ kind: controls.querySelector('#kind').value, platform: controls.querySelector('#platform').value, theme: controls.querySelector('#theme').value });
    if (controls.querySelector('#ids').checked) q.set('ids', '1');
    location.search = q.toString();
  }));
  // The folded Duo and iPad are iOS only; the tablet is Android only.
  if (m.kind === 'duo' || m.kind === 'ipad' || m.kind === 'duoOpen') m.platform = 'ios';
  if (m.kind === 'tablet') m.platform = 'android';
  const shown = STATES.filter(([, , , kinds]) => kinds.includes(m.kind));
  board.innerHTML = shown.map(([id, label, note]) => `<article class="study"><h2>${esc(label)}</h2><div class="devwrap">${renderOne(Object.assign({}, m, { screen: id }))}</div><p>${esc(note)}</p></article>`).join('');
  board.querySelectorAll('.study').forEach(st => bindGoto(st, m));
}
