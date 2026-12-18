// المتقدِّمون: بابٌ واحدٌ للتقديم في الصفحة الرئيسة (ملاحظة ٥٢٨)
//
//   التقديمُ شاملٌ لا يخصُّ فريقًا بعينه، فمكانُه الصفحةُ الرئيسةُ لا
//   شاشةُ فريقٍ من الفرق. والمنسِّقُ يرى الطلبَ في صفٍّ واحد: الاسمُ
//   والجنسيةُ ومدينةُ الإقامة واللغةُ الأمُّ والمؤهَّل، وفي آخره
//   ثلاثُ أيقونات: الهويةُ تُفتَح للنظر فيها، ثمَّ القبولُ والرفض.
//
//   وعند القبول يُسأل: في أيِّ فريقٍ قُبل؟ فيُنقَل إليه ويُرسَل إليه
//   رابطُ إتمام الإجراءات من فوره، ويبقى اسمُه في صدر قائمة فريقه
//   حتى يدخل المنصةَ ويوقِّع ميثاقَه.
import { h, fill, toast, busy, dialog, confirm, fmtDate, req } from '../ui.js';
import { db, storage, auth } from '../sb.js';
import { isManager, isAdmin, can, TRACK_LABEL, CITY } from '../store.js';
import { exportExcel } from '../teamexport.js';
import { registrationCard } from './staff.js';

const APPLIED = { translator: 'مترجم أو مراجع', coordinator: 'منسق أو إداري', field: 'مرشد مكاني' };

export async function applicantsCard() {
  if (!isAdmin() && !can('tm_view')) return null;
  const card = h('div.card.stack');
  await paint();

  async function load() {
    const [all, priv] = await Promise.all([
      db.select('profiles', { select: 'id,full_name,email,status,created_at',
        status: 'eq.pending', order: 'created_at.desc' }).catch(() => []),
      db.rpc('team_private').catch(() => [])
    ]);
    const privOf = Object.fromEntries((priv || []).map(p => [p.id, p]));
    return (all || []).map(m => {
      const v = privOf[m.id] || {};
      return {
        m,
        name: m.full_name || '—',
        nationality: v.nationality || '',
        residence: v.residence || '',
        native: v.native_lang_text || '',
        qualification: v.qualification || '',
        occupation: v.occupation || '',
        whatsapp: v.whatsapp || '',
        email: m.email || '',
        applied_as: v.applied_as || '',
        iqama: v.iqama_path || '',
        at: m.created_at || null
      };
    });
  }

  // ـــ قبولُ المتقدِّم: يُسأل عن فريقه أوّلًا، ثمَّ يُنقَل ويُبلَّغ
  async function accept(btn, r) {
    const track = h('select', { 'aria-label': 'الفريق' },
      Object.entries(TRACK_LABEL).map(([k, v]) => h('option', { value: k }, v)));
    const city = h('select', { 'aria-label': 'المدينة' },
      h('option', { value: '' }, '— اختر —'),
      Object.entries(CITY).map(([k, v]) => h('option', { value: k }, v)));
    const cityBox = h('label.field', req('مدينةُ العمل'),
      h('small', 'المسجدُ الذي يعمل فيه — تُبنى عليه دعواتُه وجداولُه'), city);
    const sync = () => { cityBox.hidden = track.value === 'translation'; };
    track.addEventListener('change', sync);
    sync();
    const mail = h('input', { type: 'checkbox', checked: true });

    const ok = await dialog({
      title: `قبولُ ${r.name}`,
      body: h('div.stack',
        h('p.small.muted', 'يُفعَّل حسابُه ويُنقَل إلى الفريق الذي قُبل فيه، '
          + 'ويبقى في صدر قائمته حتى يدخل المنصةَ ويوقِّع ميثاقَه.'),
        h('label.field', req('الفريقُ الذي قُبل فيه'), track),
        cityBox,
        h('label.check', mail, h('span', 'أرسلْ إليه رابطَ إتمام الإجراءات الآن'))),
      buttons: [
        { label: 'قبول', kind: 'primary', validate: () => {
          if (track.value !== 'translation' && !city.value) return 'حدِّدْ مدينةَ العمل';
          return true;
        }, value: () => ({ track: track.value, city: city.value, mail: mail.checked }) },
        { label: 'إلغاء', value: null }
      ]
    });
    if (!ok) return;

    await busy(btn, async () => {
      try {
        await db.rpc('admin_update_member',
          { p_member: r.m.id, p_status: 'active', p_role: null, p_languages: null });
        await db.rpc('set_member_track', { p_member: r.m.id, p_track: ok.track }).catch(() => {});
        if (ok.track !== 'translation' && ok.city) {
          await db.rpc('set_member_city', { p_member: r.m.id, p_city: ok.city }).catch(() => {});
        }
        await db.rpc('mark_accepted', { p_member: r.m.id }).catch(() => {});
        if (ok.mail) {
          try {
            await auth.recover(r.email);
            await db.rpc('mark_procedures_sent', { p_member: r.m.id }).catch(() => {});
          } catch (e) { toast('قُبل، ولم يُرسَلِ الرابط: ' + e.message, 'warn'); }
        }
        toast(`قُبل ${r.name} في ${TRACK_LABEL[ok.track]}.`, 'ok');
        paint();
      } catch (err) { toast(err.message, 'bad'); }
    });
  }

  async function reject(btn, r) {
    if (!await confirm('رفضُ الطلب',
      `يُعطَّل حسابُ ${r.name} ويبقى سجلُّه محفوظًا، فلا يضيع إن احتجتَه لاحقًا. متابعة؟`,
      'رفض')) return;
    await busy(btn, async () => {
      try {
        await db.rpc('admin_update_member',
          { p_member: r.m.id, p_status: 'disabled', p_role: null, p_languages: null });
        toast('رُفض الطلب.', 'ok');
        paint();
      } catch (err) { toast(err.message, 'bad'); }
    });
  }

  // صورةُ الهوية: تُفتَح برابطٍ موقَّتٍ في صفحةٍ جديدة
  async function openIqama(btn, r) {
    await busy(btn, async () => {
      try {
        const url = await storage.signedUrl('private-docs', r.iqama, 600);
        window.open(url, '_blank', 'noopener');
      } catch (err) { toast('تعذَّر فتحُ الصورة: ' + err.message, 'bad'); }
    });
  }

  async function paint() {
    fill(card, h('p.small.muted', 'يُحمَّل…'));
    let rows = [];
    try { rows = await load(); }
    catch (err) { fill(card, h('p.bad', err.message)); return; }

    const q = h('input', { type: 'search', 'aria-label': 'بحثٌ في المتقدِّمين',
      placeholder: 'ابحثْ بالاسم أو الجنسية أو المدينة أو اللغة أو المؤهَّل' });
    const body = h('tbody');
    const count = h('span.small.muted');
    const COLS = ['م', 'الاسم', 'الجنسية', 'مدينةُ الإقامة', 'اللغةُ الأمّ', 'المؤهَّل', 'الإجراءات'];
    const match = r => {
      const t = q.value.trim();
      if (!t) return true;
      const hay = [r.name, r.nationality, r.residence, r.native, r.qualification,
        r.occupation, r.whatsapp, r.email].join(' ').toLowerCase();
      return t.toLowerCase().split(/\s+/).every(w => hay.includes(w));
    };
    const shown = () => rows.filter(match);

    const icon = (glyph, label, cls, fn) => h('button.btn.xs.icon-btn', {
      type: 'button', class: cls || '', title: label, 'aria-label': label, onclick: fn },
      h('span', { 'aria-hidden': 'true' }, glyph));

    const draw = () => {
      const list = shown();
      count.textContent = list.length === rows.length
        ? `(${rows.length})` : `(${list.length} من ${rows.length})`;
      body.replaceChildren(...(list.length ? list.map((r, i) => h('tr',
        h('td', { 'data-label': 'م' }, String(i + 1)),
        h('td', { 'data-label': 'الاسم' }, h('b', r.name),
          r.applied_as === 'coordinator'
            ? h('div.small.muted', APPLIED.coordinator) : null),
        h('td', { 'data-label': 'الجنسية' }, r.nationality || '—'),
        h('td', { 'data-label': 'مدينةُ الإقامة' }, r.residence || '—'),
        h('td', { 'data-label': 'اللغةُ الأمّ' }, r.native || '—'),
        h('td', { 'data-label': 'المؤهَّل' }, r.qualification || '—'),
        h('td', { 'data-label': 'الإجراءات' }, h('div.row.wrap', { style: { gap: '4px' } },
          r.iqama
            ? icon('🪪', 'الاطّلاع على صورة الهوية', '', e => openIqama(e.currentTarget, r))
            : h('span.small.muted', { title: 'لم تُرفَعْ صورةُ هويته' }, '—'),
          (r.applied_as === 'coordinator' && !isManager())
            ? h('span.pill.warn', 'بانتظار المدير')
            : icon('✔', 'قبول', 'primary', e => accept(e.currentTarget, r)),
          (r.applied_as === 'coordinator' && !isManager())
            ? null
            : icon('✕', 'رفض', 'danger', e => reject(e.currentTarget, r))))))
        : [h('tr', h('td', { colspan: String(COLS.length) },
            h('p.muted', q.value.trim() ? 'لا أحدَ يطابق البحث.' : 'لا توجد طلباتٌ جديدة.')))]));
    };
    q.addEventListener('input', draw);

    const xls = h('button.btn.sm', { type: 'button' }, 'تصديرٌ إلى Excel');
    xls.onclick = () => {
      const list = shown();
      if (!list.length) return toast('لا شيءَ لتصديره.', 'warn');
      const head = ['م', 'الاسم', 'الجنسية', 'مدينةُ الإقامة', 'اللغةُ الأمّ',
        'المؤهَّل', 'العملُ الحاليّ', 'الجوّال', 'البريد', 'تاريخُ التقديم'];
      const data = [head, ...list.map((r, i) => [String(i + 1), r.name, r.nationality,
        r.residence, r.native, r.qualification, r.occupation, r.whatsapp, r.email,
        r.at ? fmtDate(r.at) : ''])];
      try { exportExcel(data, 'المتقدمون'); } catch (err) { toast(err.message, 'bad'); }
    };

    draw();
    fill(card,
      h('div.row.between.wrap', h('h3', 'المتقدِّمون ', count), h('div.row.wrap', xls)),
      h('p.small.muted', 'التقديمُ بابٌ واحدٌ لكلِّ الفرق. وعند القبول يُسأل عن الفريق، '
        + 'فيُنقَل إليه ويُرسَل إليه رابطُ إتمام الإجراءات، ويبقى في صدر قائمة فريقه '
        + 'حتى يدخل ويوقِّع ميثاقَه.'),
      rows.length ? h('label.field', 'بحث', q) : null,
      h('div.table-wrap', h('table.responsive.compact',
        h('thead', h('tr', COLS.map(t => h('th', t)))), body)));
  }

  return card;
}

// ـــ الشاشةُ المستقلّة: بابُ التقديم ورابطُه، ثمَّ جدولُ المتقدِّمين
export async function render(ctx) {
  const card = await applicantsCard();
  return h('div',
    h('div.page-head', h('div.grow',
      h('div.eyebrow', 'الفريق'), h('h1', 'المتقدِّمون'),
      h('p.muted', 'بابُ التقديم واحدٌ لكلِّ الفرق. يُنظَر في الطلب، '
        + 'فمن قُبل نُقل إلى فريقه وأُرسل إليه رابطُ إتمام الإجراءات.'))),
    registrationCard(ctx),
    card || h('p.muted', 'هذه الشاشةُ مغلقةٌ على حسابك.'));
}
