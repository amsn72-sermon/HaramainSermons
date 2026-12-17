// كشفُ التعميم مطبوعًا، وفي رأسه باركودٌ يفتحه (ملاحظة ٥٢٢)
//
//   كان كشفُ من وقَّع على التعميم يُصدَّر ورقةً مجرَّدةً لا حجّةَ فيها:
//   لا يُعرَف أحقٌّ ما فيها أم غُيِّر بعد طباعتها. فصار كشفُ التعميم
//   كشفَ الميثاق: تُحفَظ صورتُه في الخادم ساعةَ طباعته — نصُّ التعميم
//   ومن وُجِّه إليهم وحالُ كلِّ واحدٍ منهم — ويُطبَع في رأسه باركودٌ
//   يفتح تلك الصورةَ كما كانت.
//
//   وهو كشفٌ داخليٌّ: لا يفتحه إلّا إداريٌّ في المنصة يملك مفتاحَ
//   «كشوف التواقيع»، ويُسجَّل كلُّ فتحٍ — المأذونُ والممنوعُ — بصاحبه
//   ووقته وعنوانه.
import { toast, fmtDate, fmtDateTime } from './ui.js';
import { db } from './sb.js';
import { printOnLetterhead } from './lhprint.js';
import { qrDataUri } from './qr.js';
import { rosterVerifyUrl } from './sigproof.js';
import { ROLE_LABEL } from './store.js';

const esc = s => String(s ?? '').replace(/[&<>"']/g, ch =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));
const AR = n => Number(n || 0).toLocaleString('ar-SA-u-nu-latn');
const D = v => (v ? fmtDateTime(v) : '—');

// صفٌّ واحدٌ في الكشف، كما يُحفَظ وكما يُطبَع
const rowOf = r => ({
  name: r.full_name || '—',
  member_no: r.member_no || null,
  role: ROLE_LABEL[r.role] || '',
  read_at: r.read_at || null,
  signed: !!r.acked_at,
  accepted_at: r.acked_at || null,
  signed_name: r.signed_name || ''
});

export function circRosterHtml(c, rows, { code = '', kindLabel = 'تعميم' } = {}) {
  const n = rows.length;
  const signed = rows.filter(r => r.signed).length;
  const read = rows.filter(r => r.read_at).length;
  const body = String(c.body || '').split(/\n{2,}/).filter(Boolean)
    .map(p => `<p>${esc(p)}</p>`).join('');

  const table = `<table class="sheet">
  <thead class="repeat-head"><tr>
    <th style="width:9mm">م</th><th>العضو</th><th style="width:30mm">الدور</th>
    <th style="width:34mm">الاطّلاع</th><th style="width:34mm">التوقيعُ بالعلم</th>
    <th style="width:38mm">الاسمُ الموقَّعُ به</th>
  </tr></thead>
  <tbody>
${rows.map((r, i) => `    <tr>
      <td>${AR(i + 1)}</td>
      <td>${esc(r.name)}${r.member_no ? `<div style="font-size:8pt;color:#6b6257">${esc(r.member_no)}</div>` : ''}</td>
      <td>${esc(r.role || '—')}</td>
      <td>${r.read_at ? esc(D(r.read_at)) : 'لم يفتحها'}</td>
      <td>${r.signed ? esc(D(r.accepted_at)) : 'لم يوقِّعْ'}</td>
      <td>${esc(r.signed_name || '—')}</td>
    </tr>`).join('\n')}
  </tbody>
</table>`;

  return `<div class="doc">
<h1>${esc(kindLabel)}: ${esc(c.title || '')}</h1>
${body}
<h2>كشفُ التوقيع بالعلم</h2>
${code ? `<div class="seal keep"><div class="code">رمزُ الكشف
  <div class="no">${esc(code)}</div>
  <div style="font-size:8.5pt;color:#6b6257">كشفٌ داخليٌّ لا يُنشر —
    يُفتَح بمسحه لمن أُذن له</div></div>
  <div class="qr"><img src="${qrDataUri(rosterVerifyUrl(code), { margin: 1, dark: '#1d2b3a' })}"
    alt="${esc(code)}"><div>تحقَّقْ من الكشف</div></div></div>` : ''}
<p class="note">وُجِّهت إلى ${AR(n)}، اطَّلع منهم ${AR(read)}، ووقَّع بالعلم ${AR(signed)}.
  وتاريخُ الكشف ${esc(fmtDate(new Date()))}.</p>
${table}
<p class="note">هذا الكشفُ بيانٌ بمن وُجِّهت إليه هذه الرسالةُ وحالِ كلِّ واحدٍ منهم
  ساعةَ طباعته. وتفصيلُ كلِّ توقيعٍ — عنوانُ الشبكة والجهازُ وبصمةُ النصّ — محفوظٌ
  في المنصة، يُطلَب من كشف الرسالة.</p>
</div>`;
}

// حفظُ صورة الكشف وردُّ رمزها، ثمَّ طباعتُه على الكليشة
export async function printCircRoster(c, list, { kindLabel = 'تعميم' } = {}) {
  const rows = [...list].sort((a, b) =>
    (a.acked_at ? 0 : 1) - (b.acked_at ? 0 : 1)
    || String(a.full_name || '').localeCompare(String(b.full_name || ''), 'ar'))
    .map(rowOf);
  if (!rows.length) { toast('لا أحدَ في هذا الكشف.', 'warn'); return false; }

  let code = '';
  try {
    const out = await db.rpc('make_roster', {
      p_key: 'circular',
      p_version: String(c.id || '').slice(0, 8) || '1',
      p_band: kindLabel,
      p_city: null,
      p_title: `${kindLabel}: ${c.title || ''}`,
      p_note: `وُجِّهت في ${fmtDateTime(c.sent_at)}`,
      p_doc: [String(c.title || '').trim(), '', String(c.body || '').trim()].join('\n').trim(),
      p_rows: rows
    });
    code = typeof out === 'string' ? out : (out && out.make_roster) || '';
  } catch (e) {
    // وتعذُّرُ الحفظِ لا يمنع الطباعةَ: يُطبَع الكشفُ بلا باركود رأس
    toast('تعذَّر حفظُ صورة الكشف، فطُبع بلا باركود رأس: ' + (e.message || ''), 'warn');
  }
  const ok = printOnLetterhead(circRosterHtml(c, rows, { code, kindLabel }),
    { title: `كشف ${kindLabel}: ${c.title || ''}` });
  if (!ok) toast('امنعْ حجبَ النوافذ ليُفتح الكشف.', 'bad');
  return ok;
}
