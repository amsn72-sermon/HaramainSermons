// لوحةُ القرآن: الآيةُ وتفسيرُها وترجمتُها (ملاحظات ٥٠٠ و٥١٨ و٥١٩)
//
//   لوحةٌ جانبيةٌ تُفتَح بجانب الورقة ولا تُغلِقها عليه: يختار المترجمُ
//   السورةَ والآيةَ — أو يبحث بكلمةٍ منها — فيرى في مكانٍ واحد:
//   الآيةَ بالرسم العثمانيِّ من مصحف المنصة، وتحتها التفسيرَ الميسَّر،
//   وتحتهما ترجمتَها المعتمَدةَ باللغة التي يختارها من منتقي اللغات.
//
//   ويُدرِج منها ما شاء: الآيةَ كلَّها أو كلماتٍ منها ينقرها فتُستثنى.
//   والإدراجُ يقع في الموضع الذي حدَّده في الورقة قبل فتح اللوحة، لا
//   في أوّلها. والمدرَجُ نصٌّ عاديٌّ يُحرَّر ويُنقَل ويُلوَّن ويُحذَف
//   بعضُه، ويبقى مرجعُه معه فيُقابَل بأصله عند الحفظ: الحذفُ مباحٌ
//   والتحريفُ مكشوف.
//
//   والحديثُ الشريفُ ليس له لوحة: يُكتَب في المتن كسائر الكلام.
import { h, fill, toast } from './ui.js';
import { db } from './sb.js';

const AR = n => Number(n || 0).toLocaleString('ar-SA-u-nu-latn');
const AN = n => String(n ?? '').replace(/[0-9]/g, d => '٠١٢٣٤٥٦٧٨٩'[Number(d)]);
const esc = s => String(s ?? '').replace(/[&<>"']/g, ch =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));

let readyCache = null;
let suraCache = null;
let trEditions = null;
let tafsirEdition = null;
// آخرُ لغةٍ اختارها المترجمُ في اللوحة، تُحفَظ في متصفِّحه (ملاحظة ٥٢٠)
const LANG_KEY = 'hs.quran.lang';

// هل حُمِّل المصحفُ في الخادم؟ يُسأل مرّةً في الجلسة
export async function quranReady() {
  if (readyCache !== null) return readyCache;
  try {
    const v = await db.rpc('quran_ready');
    const o = Array.isArray(v) ? v[0] : v;
    readyCache = !!(o && o.ready);
  } catch { readyCache = false; }
  return readyCache;
}

async function suras() {
  if (suraCache) return suraCache;
  try {
    const r = await db.select('quran_suras', { select: 'sura,name_ar,ayat', order: 'sura.asc' });
    suraCache = Array.isArray(r) ? r : [];
  } catch { suraCache = []; }
  return suraCache;
}

async function editions() {
  if (trEditions) return trEditions;
  try {
    const r = await db.rpc('quran_tr_ready');
    trEditions = Array.isArray(r) ? r : [];
  } catch { trEditions = []; }
  return trEditions;
}

async function tafsirInfo() {
  if (tafsirEdition !== null) return tafsirEdition;
  try {
    const r = await db.rpc('quran_tafsir_ready');
    const o = Array.isArray(r) ? r[0] : r;
    tafsirEdition = (o && o.ayat > 0) ? o : false;
  } catch { tafsirEdition = false; }
  return tafsirEdition;
}

// ـــ تقطيعُ الآية كلماتٍ، كلُّ كلمةٍ تُنقَر فتُستثنى أو تعود
const words = t => String(t || '').trim().split(/\s+/).filter(Boolean);

// ـــ صورةُ الآية في المتن: نصٌّ عاديٌّ يحمل مرجعَه (ملاحظة ٥١٩)
//
//   كانت قطعةً مغلقةً لا تُحرَّر، فلم يكن المترجمُ يحذف منها كلمةً ولا
//   يلوِّنها ولا ينقلها. فصارت نصًّا عاديًّا: الصفُّ والمرجعُ باقيان
//   للمقابلة في الخادم، والتحريرُ مفتوحٌ كسائر المتن.
export function ayaHtml(rows, tr = '') {
  if (!rows.length) return '';
  // ـــ المرجعُ يُبنى مُدًى متَّصلةً: «٢:١-٣» للمتَّصل، وتُفصَل المدى
  //   بفاصلةٍ إن جُمعت آياتٌ من مواضعَ شتّى
  const runs = [];
  for (const r of rows) {
    const last = runs[runs.length - 1];
    if (last && last.sura === r.sura && r.aya === last.to + 1) { last.to = r.aya; continue; }
    runs.push({ sura: r.sura, from: r.aya, to: r.aya, name: r.sura_name || '' });
  }
  const ref = runs.map(x => `${x.sura}:${x.from}${x.to > x.from ? `-${x.to}` : ''}`).join(',');
  const label = [...new Set(runs.map(x => x.name).filter(Boolean))].join('، ');
  // ـــ رقمُ الآية في دارته كما في المصحف: الخطُّ العثمانيُّ يرسمها من
  //   تلقائه، فلا يُزاد عليها محرفُ «نهاية الآية»
  //   ولا يُكتَب الرقمُ إن أُدرج بعضُ الآية، إذ لم تتمّ
  const text = rows.map(r => (r.partial ? r.text_uthmani : `${r.text_uthmani} ${AN(r.aya)}`)).join(' ');
  const some = rows.some(r => r.partial);
  return `<span class="aya" dir="rtl" data-aya="${esc(ref)}">`
    + `﴿${esc(text)}﴾`
    + `<span class="aya-ref"> [${esc(label)}${some ? ' — بعضُ الآية' : ''}]</span></span>`
    // ترجمةُ الآية المعتمَدةُ بعدها، وهي محرَّرةٌ يتصرَّف فيها المترجم
    + (tr ? ` <span class="aya-tr">${esc(tr)}</span>` : '')
    + '&nbsp;';
}

// =====================================================================
// اللوحةُ الجانبية
// =====================================================================
let openDock = null;

// onInsert(html) تُستدعى عند الإدراج، وعلى المحرِّر أن يضعه في موضع
//   المؤشِّر المحفوظ. lang لغةُ المسار، وهي أوّلُ ما يُعرَض في المنتقي.
export async function quranPanel({ lang = '', onInsert } = {}) {
  if (openDock) { openDock.close(); return; }
  if (!(await quranReady())) {
    toast('لم يُحمَّل المصحفُ في الخادم بعد — راجعْ مديرَ المشروع.', 'warn');
    return;
  }
  const list = await suras();
  const eds = await editions();
  const taf = await tafsirInfo();

  // ـــ منتقي لغة الترجمة (ملاحظة ٥٢٠)
  let saved = '';
  try { saved = localStorage.getItem(LANG_KEY) || ''; } catch { /* */ }
  const has = c => eds.some(e => e.lang === c);
  let cur = has(saved) ? saved : (has(lang) ? lang : (eds[0]?.lang || ''));
  const langSel = h('select', { 'aria-label': 'لغةُ الترجمة المعتمَدة' },
    h('option', { value: '' }, 'بلا ترجمة'),
    eds.map(e => h('option', { value: e.lang, selected: e.lang === cur ? true : null },
      `${e.title}${e.translator ? ` — ${e.translator}` : ''}`)));
  langSel.value = cur;

  const sura = h('select', { 'aria-label': 'السورة' },
    h('option', { value: '' }, 'السورة'),
    list.map(s => h('option', { value: String(s.sura) },
      `${AR(s.sura)} — ${s.name_ar} (${AR(s.ayat)})`)));
  const from = h('input', { type: 'number', min: '1', max: '286', placeholder: 'من', 'aria-label': 'من آية' });
  const to = h('input', { type: 'number', min: '1', max: '286', placeholder: 'إلى', 'aria-label': 'إلى آية' });
  const q = h('input', { type: 'search', placeholder: 'أو ابحثْ بكلمةٍ من الآية', 'aria-label': 'البحث في نص الآيات' });
  const box = h('div.qd-list');
  const joinBox = h('input', { type: 'checkbox', checked: true });

  // الحالة: الآياتُ المعروضة، والمختارُ منها، والكلماتُ المستثناة
  let rows = [];
  const chosen = new Set();              // «سورة:آية»
  const dropped = new Map();             // «سورة:آية» → Set(رقم الكلمة)

  const keyOf = r => `${r.sura}:${r.aya}`;
  const kept = r => {
    const out = dropped.get(keyOf(r)) || new Set();
    const w = words(r.text_uthmani);
    return { text: w.filter((_, i) => !out.has(i)).join(' '), partial: out.size > 0, all: w.length };
  };

  const insertBtn = h('button.btn.sm.primary', { type: 'button' }, 'أدرِجِ المختار');
  const count = h('span.small.muted');
  const paintCount = () => {
    count.textContent = chosen.size ? `المختار: ${AR(chosen.size)} آية` : 'لم تختَرْ شيئًا بعد';
    insertBtn.disabled = !chosen.size;
  };

  function ayaRow(r) {
    const key = keyOf(r);
    const out = dropped.get(key) || new Set();
    const pick = h('input', { type: 'checkbox', checked: chosen.has(key),
      'aria-label': `اختيارُ ${r.sura_name || ''} ${r.aya}` });
    pick.onchange = () => { pick.checked ? chosen.add(key) : chosen.delete(key); paintCount(); };

    // كلماتُ الآية: نقرُ الكلمة يستثنيها من الإدراج، ونقرُها ثانيةً يعيدها
    const wordEls = words(r.text_uthmani).map((w, i) => {
      const b = h('button.qd-w', { type: 'button', class: out.has(i) ? 'off' : '',
        title: out.has(i) ? 'انقرْ لإعادة الكلمة' : 'انقرْ لاستثناء الكلمة' }, w);
      b.onclick = () => {
        const s = dropped.get(key) || new Set();
        s.has(i) ? s.delete(i) : s.add(i);
        dropped.set(key, s);
        b.classList.toggle('off', s.has(i));
        b.title = s.has(i) ? 'انقرْ لإعادة الكلمة' : 'انقرْ لاستثناء الكلمة';
        if (!chosen.has(key)) { chosen.add(key); pick.checked = true; paintCount(); }
      };
      return b;
    });
    const reset = h('button.btn.xs.ghost', { type: 'button' }, 'أعِدِ الآيةَ كاملة');
    reset.onclick = () => { dropped.delete(key); draw(); };

    const one = h('button.btn.xs', { type: 'button' }, 'أدرِجْ هذه');
    one.onclick = () => doInsert([r]);

    return h('div.qd-aya',
      h('div.row.between.qd-aya-head',
        h('label.check', pick, h('b', `${r.sura_name || ''} ${AR(r.aya)}`)),
        h('span.row', out.size ? reset : null, one)),
      h('div.qd-text', { dir: 'rtl' }, wordEls),
      taf ? h('details.qd-taf',
        h('summary', 'التفسيرُ الميسَّر'),
        h('p', r.tafsir || 'لم يُحمَّلْ تفسيرُ هذه الآية.')) : null,
      cur ? h('div.qd-tr', { dir: 'auto' },
        r.tr || h('span.muted', 'لا ترجمةَ معتمَدةٌ لهذه الآية في هذه اللغة.')) : null);
  }

  const draw = () => {
    fill(box, rows.length ? rows.map(ayaRow)
      : [h('p.small.muted', 'اختَرْ سورةً أو ابحثْ بكلمة.')]);
    paintCount();
  };

  const load = async () => {
    fill(box, h('p.small.muted', 'يُحمَّل…'));
    try {
      const r = await db.rpc('quran_pick', {
        p_sura: sura.value ? Number(sura.value) : null,
        p_from: from.value ? Number(from.value) : null,
        p_to: to.value ? Number(to.value) : null,
        p_q: q.value.trim() || null, p_limit: 60, p_lang: cur || null
      });
      rows = Array.isArray(r) ? r : [];
      chosen.clear();
      dropped.clear();
      draw();
    } catch (e) { fill(box, h('p.bad', e.message)); }
  };
  sura.onchange = load; from.oninput = load; to.oninput = load;
  langSel.onchange = () => {
    cur = langSel.value;
    try { localStorage.setItem(LANG_KEY, cur); } catch { /* */ }
    if (rows.length) load(); else draw();
  };
  let t = 0;
  q.oninput = () => { clearTimeout(t); t = setTimeout(load, 300); };

  // ـــ الإدراج: في موضع المؤشِّر الذي حُدِّد قبل فتح اللوحة
  function doInsert(picked) {
    if (!picked.length) return;
    const made = picked.map(r => { const k = kept(r); return { ...r, text_uthmani: k.text, partial: k.partial }; })
      .filter(r => r.text_uthmani);
    if (!made.length) { toast('لم يبقَ من الآية شيءٌ يُدرَج.', 'warn'); return; }
    let html;
    if (joinBox.checked && made.length > 1) {
      const tr = made.map(r => r.tr).filter(Boolean).join(' ');
      html = ayaHtml(made, made.every(r => r.tr) ? tr : '');
    } else {
      html = made.map(r => ayaHtml([r], r.tr || '')).join('');
    }
    if (typeof onInsert === 'function') onInsert(html);
    toast('أُدرِجَ في موضع المؤشِّر.', 'ok');
  }
  insertBtn.onclick = () => doInsert(rows.filter(r => chosen.has(keyOf(r))));

  const closeBtn = h('button.btn.xs.ghost', { type: 'button', 'aria-label': 'إغلاقُ اللوحة' }, '✕');
  const dock = h('aside.quran-dock', { role: 'complementary', 'aria-label': 'لوحةُ القرآن' },
    h('div.qd-head',
      h('b', '﴿ لوحةُ القرآن ﴾'), h('div.spacer'), closeBtn),
    h('div.qd-tools',
      h('label.field', 'السورة', sura),
      h('div.row.wrap',
        h('label.field.tight', 'من آية', from),
        h('label.field.tight', 'إلى آية', to)),
      h('label.field', 'بحثٌ في النصّ', q),
      h('label.field', 'لغةُ الترجمة المعتمَدة', langSel),
      h('p.small.muted', taf
        ? `التفسيرُ المعروض: ${taf.title}${taf.source ? ` — ${taf.source}` : ''}.`
        : 'لم يُحمَّلِ التفسيرُ الميسَّر في الخادم بعد.'),
      h('p.small.muted', 'انقرْ كلمةً من الآية لتستثنيَها من الإدراج، وانقرْها ثانيةً لتعود. '
        + 'والمدرَجُ نصٌّ عاديٌّ تحرِّره وتنقله وتلوِّنه، ومرجعُه محفوظٌ معه.')),
    box,
    h('div.qd-foot',
      h('label.check', joinBox, h('span.small', 'اجمعِ المختارَ في قطعةٍ واحدة')),
      h('div.spacer'), count, insertBtn));

  const close = () => {
    dock.remove();
    document.body.classList.remove('with-quran-dock');
    document.removeEventListener('keydown', onKey);
    openDock = null;
  };
  const onKey = e => { if (e.key === 'Escape') close(); };
  closeBtn.onclick = close;
  document.addEventListener('keydown', onKey);
  document.body.append(dock);
  document.body.classList.add('with-quran-dock');
  openDock = { close, el: dock };
  draw();
  sura.focus();
  return openDock;
}

// ـــ مراجعةُ المحفوظ: الموسومُ يُقابَل بأصله، والمكتوبُ بالأيدي يُكشَف
//
//   وتُستدعى عند الحفظ، فإن ظهر خللٌ عُرض على المترجم ولم يُمنَع حفظُه.
export async function reviewAyat(html, plain) {
  const spans = [];
  try {
    const doc = new DOMParser().parseFromString(`<body>${html || ''}</body>`, 'text/html');
    for (const el of doc.querySelectorAll('[data-aya]')) {
      spans.push({ ref: el.getAttribute('data-aya'),
        // ويُطرَح مرجعُ الآية وأقواسُها من المقابلة
        text: (el.textContent || '').replace(/\[[^\]]*\]/g, '').replace(/[﴿﴾]/g, '') });
    }
  } catch { /* نصٌّ لا يُقرأ: تُترَك المراجعة */ }
  if (!spans.length && !plain) return null;
  try {
    const v = await db.rpc('check_ayat', { p_spans: spans, p_body: plain || null });
    const o = Array.isArray(v) ? v[0] : v;
    if (!o || !o.ready) return null;
    const bad = Array.isArray(o.bad) ? o.bad : [];
    const typed = Array.isArray(o.typed) ? o.typed : [];
    return (bad.length || typed.length) ? { bad, typed } : null;
  } catch { return null; }
}

export function ayatReport(r) {
  return h('div.stack',
    r.bad.length ? h('div.stack',
      h('h3', `آياتٌ خولفت عن أصلها (${AR(r.bad.length)})`),
      h('p.small.muted', 'حذفُ بعضِ الآية مباحٌ، وإنما يُنبَّه على ما زِيد فيها أو بُدِّل '
        + 'أو قُدِّم وأُخِّر. أعِدْ إدراجَها من لوحة القرآن ليُكتَب نصُّها كما هو.'),
      h('ul', r.bad.map(b => h('li', `${b.ref} — ${b.why}`)))) : null,
    r.typed.length ? h('div.stack',
      h('h3', `نصٌّ قرآنيٌّ كُتب في المتن (${AR(r.typed.length)})`),
      h('p.small.muted', 'الأولى أن يُدرَج بالرسم العثمانيِّ من لوحة القرآن، '
        + 'ثمَّ تُكتَب ترجمتُه تحته. والأمرُ إليك.'),
      h('ul', r.typed.map(t2 => h('li', h('b.aya-pick', t2.text),
        h('span.small.muted', ` [${t2.sura || ''}: ${AR(t2.aya)}]`))))) : null);
}
