import { h, toast, busy, dialog, req } from '../ui.js';
import { auth, db, storage } from '../sb.js';
import { state, loadProfile, STATUS_LABEL } from '../store.js';
import { brand, themeToggle, footer } from './shell.js';
import { NATIONALITIES } from '../nationalities.js';

function frame(...children) {
  return h('div',
    h('header.topbar', h('div.inner', brand(undefined, undefined, '/app'), h('div.spacer'),
      // يطّلع المسؤولون على تعريف المنصة دون تسجيل (ملاحظة ٩١)
      h('a.btn.sm.ghost', { href: '/about' }, 'عن المنصة'),
      themeToggle())),
    h('main#main.auth-wrap', children),
    footer());
}

// ـــ إطارُ صفحة التقديم: محيَّدٌ لا يدلُّ على جهةٍ ولا على مشروع
//   (ملاحظة ٥١٤)
//
//   المتقدِّمون كثيرون، ولا يُعلَم موضعُ عملِ الواحد منهم إلّا بعد
//   النظر في طلبه، فلا يُشعَر أحدٌ بالقبول بمجرَّد فتحه الصفحة. فلا
//   شعارَ في ترويستها ولا اسمَ هيئةٍ ولا اسمَ مشروع، ولا زرَّ «عن
//   المنصة»، ولا تذييلَ باسم الجهة. وعنوانُ التبويب كذلك محيَّد.
//   والرابطُ باقٍ كما هو: لا يدلُّ على الجهة، وبياناتُ المقبول تبقى
//   في مكانها فلا تُنقَل.
const APPLY_TITLE = 'استمارةُ التقديم';

// ما يُسأل عنه بعد اختيار المهنة (ملاحظة ٥٣٠)
const JOB_DETAIL = {
  'موظف': { label: 'جهةُ العمل', ph: 'مثال: وزارة التعليم', miss: 'اكتبْ جهةَ عملك' },
  'طالب': { label: 'مكانُ الدراسة', ph: 'مثال: جامعة أم القرى — كلية اللغات',
            hint: 'الجامعةُ أو المعهدُ والتخصُّصُ إن شئت', miss: 'اكتبْ مكانَ دراستك' },
  'أعمال حرة': { label: 'طبيعةُ العمل', ph: 'مثال: ترجمةٌ حرّة', miss: 'اكتبْ طبيعةَ عملك' },
  'أخرى': { label: 'اكتبْ مهنتَك', ph: 'مهنتُك', miss: 'اكتبْ مهنتَك' }
};
function applyFrame(...children) {
  try { document.title = APPLY_TITLE; } catch { /* */ }
  return h('div.apply-page',
    h('header.topbar.plain', h('div.inner',
      h('b.apply-mark', APPLY_TITLE), h('div.spacer'), themeToggle())),
    h('main#main.auth-wrap', children),
    h('footer.site', h('div.inner', h('span.small.muted',
      'تُستخدم البياناتُ للنظر في الطلب لا غير.'))));
}
const errorsBox = () => h('div.form-errors', { hidden: true, role: 'alert' });
function showErrors(box, list) {
  box.replaceChildren(h('ul', list.map(e => h('li', e))));
  box.hidden = !list.length;
  if (list.length) box.scrollIntoView({ block: 'center', behavior: 'smooth' });
}

// ---------------------------------------------------------------------
export async function login(ctx) {
  if (auth.session) { ctx.navigate('/app', { replace: true }); return h('div'); }
  const email = h('input', { type: 'email', autocomplete: 'username', required: true, dir: 'ltr' });
  const password = h('input', { type: 'password', autocomplete: 'current-password', required: true, dir: 'ltr' });
  const errs = errorsBox();
  const submit = h('button.btn.primary', { type: 'submit' }, 'دخول');

  const form = h('form.stack', { onsubmit: e => {
    e.preventDefault();
    busy(submit, async () => {
      try {
        await auth.signIn(email.value.trim(), password.value);
        await loadProfile();
        ctx.navigate(ctx.query.get('next') || '/app', { replace: true });
      } catch (err) { showErrors(errs, [err.message]); }
    });
  } },
    h('div', h('h2', 'تسجيل الدخول'), h('p.muted.small', 'يحدد الحساب نوع المستخدم ومساحة العمل تلقائيًا.')),
    errs,
    h('label.field', 'البريد الإلكتروني', email),
    h('label.field', 'كلمة المرور', password),
    submit,
    h('div.row', h('a', { href: '/register' }, 'تقديمُ طلبٍ جديد'), h('span.muted', '·'),
      h('a', { href: '#', onclick: async e => {
        e.preventDefault();
        // نافذة مستقلة لكتابة البريد ثم الإرسال (ملاحظة ٦٤)
        const box = h('input', { type: 'email', dir: 'ltr', autocomplete: 'username', value: email.value.trim() });
        const to = await dialog({
          title: 'استعادة كلمة المرور',
          body: h('div.stack',
            h('p.small.muted', 'اكتب بريدك المسجَّل في المنصة، ونرسل إليه رابط تعيين كلمة مرور جديدة.'),
            h('label.field', 'البريد الإلكتروني', box)),
          buttons: [
            { label: 'إرسال الرابط', kind: 'primary', validate: () => {
              if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(box.value.trim())) { toast('البريد الإلكتروني غير صحيح.', 'bad'); return false; }
              return true;
            }, value: () => box.value.trim() },
            { label: 'إلغاء', value: null }
          ]
        });
        if (!to) return;
        try { await auth.recover(to); toast('أرسلنا رابط استعادة كلمة المرور إلى بريدك، وراجع مجلد البريد غير المرغوب إن تأخر.', 'ok'); }
        catch (err) { showErrors(errs, [err.message]); }
      } }, 'نسيت كلمة المرور')),
);
  return frame(h('div.card.auth-card.login-panel', form));
}

// ---------------------------------------------------------------------
export async function register(ctx) {
  // باب التسجيل: يفتحه مدير المشروع ويغلقه، فلا يُملأ نموذجٌ يُردّ (ملاحظة ١٧٤)
  const reg = await db.rpc('registration_state').then(r => (Array.isArray(r) ? r[0] : r) || {})
    .catch(() => ({ open: true }));
  if (reg.open === false) {
    // والبطاقةُ محيَّدةٌ كالصفحة: لا اسمَ جهةٍ ولا مشروعٍ ولا زرَّ
    //   «عن المنصة» (ملاحظتا ٥١٤ و٥١٥)
    return applyFrame(h('div.card.auth-card.stack',
      h('h2', 'بابُ التقديم مغلقٌ حاليًّا'),
      h('p', reg.note || 'بابُ التقديم مغلقٌ في الوقت الحالي، فلا تُستقبَل طلباتٌ جديدة. '
        + 'ويُفتَح حين تُطلَب دفعةٌ جديدة، فعاودِ الزيارةَ بعد حين.'),
      h('div.row', h('a.btn', { href: '/login' }, 'لديك حساب؟ الدخول'))));
  }

  const f = {
    full_name: h('input', { autocomplete: 'name', required: true,
      placeholder: 'الاسم الأول واسم الأب واسم العائلة' }),
    nationality: h('input', { list: 'ap-nat', autocomplete: 'off', required: true,
      placeholder: 'مثال: سعودي' }),
    email: h('input', { type: 'email', autocomplete: 'email', required: true, dir: 'ltr' }),
    whatsapp: h('input', { type: 'tel', autocomplete: 'tel', dir: 'ltr', required: true,
      placeholder: '+9665XXXXXXXX' }),
    residence: h('input', { autocomplete: 'address-level2', required: true,
      placeholder: 'مدينةُ إقامتك الآن' }),
    native_lang: h('input', { required: true, placeholder: 'لغتُك الأمّ التي نشأتَ عليها' }),
    qualification: h('input', { required: true, placeholder: 'مثال: بكالوريوس — لغات وترجمة' }),
    // ـــ المهنةُ الحاليّةُ خياراتٌ لا كتابةٌ حرّة، ويُسأل عن تفصيلها
    //   بحسب ما يختار (ملاحظة ٥٣٠)
    job: h('select', { 'aria-label': 'المهنةُ الحاليّة' },
      h('option', { value: '' }, '— اختر —'),
      h('option', { value: 'موظف' }, 'موظَّف'),
      h('option', { value: 'طالب' }, 'طالب'),
      h('option', { value: 'مقيم' }, 'مقيم'),
      h('option', { value: 'أعمال حرة' }, 'أعمالٌ حرّة'),
      h('option', { value: 'لا يوجد' }, 'لا عملَ لي الآن'),
      h('option', { value: 'أخرى' }, 'أخرى')),
    job_detail: h('input', { placeholder: 'اكتبْه هنا' }),
    // ـــ لا يتقدَّم إلّا من يملك هويةً وطنيةً أو إقامة (ملاحظة ٥٢٤)
    //   فلا خانةَ لنوع الهوية ولا لجواز السفر
    national_id: h('input', { inputmode: 'numeric', dir: 'ltr', maxlength: 10, required: true,
      placeholder: '1XXXXXXXXX أو 2XXXXXXXXX' }),
    id_photo: h('input', { type: 'file', accept: 'image/jpeg,image/png,image/webp' }),
    consent: h('input', { type: 'checkbox' })
  };
  const natList = h('datalist#ap-nat', NATIONALITIES.map(n => h('option', { value: n })));

  // ـــ تفصيلُ المهنة: لكلِّ خيارٍ سؤالُه، ومن لا سؤالَ له لا يُسأل
  const detailLabel = h('span');
  const detailHint = h('small');
  const detailBox = h('label.field', detailLabel, detailHint, f.job_detail);
  const drawJob = () => {
    const d = JOB_DETAIL[f.job.value];
    detailBox.hidden = !d;
    if (!d) { f.job_detail.value = ''; return; }
    detailLabel.replaceChildren(req(d.label));
    detailHint.textContent = d.hint || '';
    f.job_detail.placeholder = d.ph || '';
  };
  f.job.addEventListener('change', drawJob);
  drawJob();
  // والمحفوظُ جملةٌ واحدة: «طالب — جامعة أم القرى»
  const jobText = () => {
    const base = f.job.value;
    const d = f.job_detail.value.trim();
    return d ? `${base} — ${d}` : base;
  };

  const errs = errorsBox();
  const submit = h('button.btn.primary', { type: 'submit' }, 'إرسالُ الطلب');

  function validate() {
    const e = [];
    const name = f.full_name.value.trim();
    if (name.length < 3) e.push('اكتب اسمك الثلاثيَّ كما في الهوية');
    else if (name.split(/\s+/).filter(Boolean).length < 3) e.push('الاسمُ ثلاثيٌّ كما في الهوية');
    if (!f.nationality.value.trim()) e.push('اكتب الجنسية');
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f.email.value.trim())) e.push('البريد الإلكتروني غير صحيح');
    if (!f.whatsapp.value.trim()) e.push('رقم الجوال بيان أساسي');
    else if (!/^\+?[0-9\s-]{8,16}$/.test(f.whatsapp.value.trim())) e.push('رقم الجوال غير صحيح');
    if (!f.residence.value.trim()) e.push('اكتب مدينة الإقامة');
    if (!f.native_lang.value.trim()) e.push('اكتب اللغة الأم');
    if (!f.qualification.value.trim()) e.push('اكتب المؤهل العلمي والتخصص');
    if (!f.job.value) e.push('حدِّدِ المهنةَ الحاليّة');
    else if (JOB_DETAIL[f.job.value] && !f.job_detail.value.trim()) {
      e.push(JOB_DETAIL[f.job.value].miss);
    }
    const nid = f.national_id.value.trim();
    if (!nid) e.push('رقمُ الهوية الوطنية أو الإقامة بيانٌ أساسيّ');
    else if (!/^[12][0-9]{9}$/.test(nid)) {
      e.push('رقمُ الهوية أو الإقامة: عشرةُ أرقامٍ تبدأ بـ١ (هوية) أو ٢ (إقامة)');
    }
    const img = f.id_photo.files && f.id_photo.files[0];
    if (!img) e.push('أرفِقْ صورةَ الهوية الوطنية أو الإقامة');
    else if (img.size > 5 * 1024 * 1024) e.push('صورةُ الهوية: خمسةُ ميغابايت على الأكثر');
    else if (!/^image\/(jpeg|png|webp)$/.test(img.type)) e.push('صورةُ الهوية: JPG أو PNG أو WebP');
    if (!f.consent.checked) e.push('يلزم الإقرار بصحة المعلومات');
    return e;
  }

  // ـــ لا كلمةَ مرورٍ على المتقدِّم (ملاحظة ٥٢٣)
  //
  //   أكثرُ المتقدِّمين لا يُقبَلون، فلا معنى لأن يختار الواحدُ منهم
  //   كلمةَ مرورٍ لحسابٍ قد لا يُفتَح. فتُولَّد هنا كلمةٌ عشوائيةٌ لا
  //   يراها هو ولا نحن ولا تُحفَظ في مكان، إنّما تُستعمَل لحظةَ الإنشاء
  //   لرفع صورة هويته ثمَّ تُنسى. فإن قُبل طلبُه أُرسل إليه رابطُ تعيين
  //   كلمةِ مروره، فيُتِمّ إجراءاته حينئذٍ.
  const madePassword = () => {
    const a = new Uint8Array(24);
    (crypto || window.crypto).getRandomValues(a);
    return 'Hs!' + btoa(String.fromCharCode(...a)).replace(/[^A-Za-z0-9]/g, '') + 'x9';
  };

  // ـــ صورةُ الهوية تُرفَع بعد إنشاء الحساب لا قبلَه: الرفعُ لا يكون
  //   إلّا بجلسةٍ قائمة. فإن ردَّ الخادمُ جلسةً مع الإنشاء رُفعت الصورةُ
  //   من فورها، وإلّا جُرِّب الدخولُ بما كُتب. فإن تعذَّر — والبريدُ
  //   يُطلَب تأكيدُه — أُخبِر المتقدِّمُ أنَّها تُرفَع عند أوّل دخول،
  //   والشاشةُ هناك تنتظرها (ملاحظة ٥١٦).
  async function uploadId(email, password, file) {
    if (!file) return false;
    try {
      if (!auth.session) { try { await auth.signIn(email, password); } catch { return false; } }
      if (!auth.session) return false;
      const uid = auth.user?.id || (await auth.loadUser())?.id;
      if (!uid) return false;
      const ext = (file.type.split('/')[1] || 'jpg').replace('jpeg', 'jpg');
      const path = `${uid}/iqama-${Date.now()}.${ext}`;
      await storage.upload('private-docs', path, file);
      await db.rpc('set_my_iqama', { p_path: path });
      return true;
    } catch { return false; }
  }

  const form = h('form.stack', { novalidate: true, onsubmit: e => {
    e.preventDefault();
    const list = validate();
    showErrors(errs, list);
    if (list.length) return;
    busy(submit, async () => {
      const email = f.email.value.trim();
      const password = madePassword();
      try {
        const out = await auth.signUp(email, password, {
          full_name: f.full_name.value.trim(),
          nationality: f.nationality.value.trim(),
          whatsapp: f.whatsapp.value.trim(),
          residence: f.residence.value.trim(),
          native_lang_text: f.native_lang.value.trim(),
          qualification: f.qualification.value.trim(),
          occupation: jobText(),
          national_id: f.national_id.value.trim(),
          id_type: 'national',
          applied_as: 'translator'
        });
        // الجلسةُ قد تُردُّ مع الإنشاء إن لم يُطلَب تأكيدُ البريد
        auth.adopt(out);
        const up = await uploadId(email, password, f.id_photo.files[0]);
        // ولا تبقى جلسةٌ مفتوحةٌ على جهازه بعد الإرسال
        try { await auth.signOut(); } catch { /* */ }
        form.replaceWith(h('div.stack',
          h('h2', 'وصل طلبُك'),
          h('p', 'سُجِّل طلبُك، وسيُنظَر فيه. فإن قُبل وصلك على بريدك رابطٌ '
            + 'تُتِمُّ به إجراءاتك وتختار فيه كلمةَ مرورك، ويُبلَّغ المقبولُ '
            + 'بموضع العمل وتفصيله حينئذٍ.'),
          h('p.small.muted', 'ولا يلزمك الآن شيءٌ آخر، ولم نسألك كلمةَ مرور.'),
          up ? null : h('div.form-errors', { role: 'alert' },
            h('b', '⚠ لم تُرفَعْ صورةُ هويتك.'),
            h('p.small', 'والطلبُ لا يكتمل بغيرها. أعِدِ المحاولةَ بعد قليلٍ '
              + 'بصورةٍ أصغرَ حجمًا، فإن تعذَّر فراسِلْنا.')),
          h('a.btn', { href: '/login' }, 'صفحةُ الدخول')));
      } catch (err) { showErrors(errs, [err.message]); }
    });
  } },
    h('h2', 'بياناتُ المتقدِّم'),
    h('p.muted', 'تعبئةُ هذه الاستمارة تسجيلُ رغبةٍ في العمل، ولا يترتَّب عليها '
      + 'قبولٌ ولا التزام. املأ بياناتِك كاملةً، وتُدرَس الطلباتُ، فمن قُبل تواصلنا معه.'),
    errs,
    natList,
    h('div.grid-2',
      h('label.field', req('الاسمُ الثلاثيُّ كما في الهوية'), f.full_name),
      h('label.field', req('الجنسية'), f.nationality),
      h('label.field', req('الجوَّال (واتساب)'), h('small', 'عليه يصلك الجواب'), f.whatsapp),
      h('label.field', req('البريد الإلكتروني'), h('small', 'به تدخل، وعليه يصلك الجواب'), f.email),
      h('label.field', req('مدينةُ الإقامة'), f.residence),
      h('label.field', req('اللغةُ الأمّ'), f.native_lang),
      h('label.field', req('المؤهَّلُ العلميُّ والتخصُّص'), f.qualification),
      h('label.field', req('المهنةُ الحاليّة'), f.job),
      detailBox,
      h('label.field', req('رقمُ الهوية الوطنية أو الإقامة'),
        h('small', 'عشرةُ أرقام — بيانٌ أساسيٌّ لا يُعدَّل لاحقًا'), f.national_id)),
    h('label.field', req('صورةُ الهوية الوطنية أو الإقامة'),
      h('small', 'صورةٌ واضحةٌ للوجه الأمامي من الهوية الوطنية أو الإقامة — '
        + 'JPG أو PNG أو WebP، خمسةُ ميغابايت على الأكثر'),
      f.id_photo),
    h('label.check.top', f.consent, 'أقرّ بأن جميع المعلومات التي أدخلتها صحيحة، وأتحمّل مسؤولية صحتها.'),
    h('p.small.muted', 'تُستخدم بياناتُك للنظر في طلبك لا غير، ولا يطَّلع على الهوية والإقامة إلّا من يراجع الطلبات.'),
    submit,
    h('a', { href: '/login' }, 'لديك حساب؟ الدخول'));
  return applyFrame(h('div.card.auth-card.wide', form));
}

// ---------------------------------------------------------------------
export async function reset(ctx) {
  const pw = h('input', { type: 'password', autocomplete: 'new-password', dir: 'ltr' });
  const pw2 = h('input', { type: 'password', autocomplete: 'new-password', dir: 'ltr' });
  const errs = errorsBox();
  const submit = h('button.btn.primary', { type: 'submit' }, 'حفظ كلمة المرور');
  if (!auth.session) {
    return frame(h('div.card.auth-card', h('h2', 'الرابط غير صالح'), h('p', 'افتح رابط الاستعادة من بريدك مرة أخرى، أو اطلب رابطًا جديدًا من صفحة الدخول.'), h('a.btn', { href: '/login' }, 'الدخول')));
  }
  return frame(h('div.card.auth-card', h('form.stack', { onsubmit: e => {
    e.preventDefault();
    const list = [];
    if (pw.value.length < 8) list.push('كلمة المرور 8 أحرف على الأقل');
    if (pw.value !== pw2.value) list.push('كلمتا المرور غير متطابقتين');
    showErrors(errs, list);
    if (list.length) return;
    busy(submit, async () => {
      try { await auth.updatePassword(pw.value); toast('تم تحديث كلمة المرور.', 'ok'); ctx.navigate('/app', { replace: true }); }
      catch (err) { showErrors(errs, [err.message]); }
    });
  } }, h('h2', 'كلمة مرور جديدة'), errs, h('label.field', 'كلمة المرور', pw), h('label.field', 'تأكيدها', pw2), submit)));
}

// ---------------------------------------------------------------------
// صفحة العضو غير المفعّل: حالة الطلب ورفع صورة الإقامة
export async function pending() {
  const p = state.profile;
  const [priv] = await db.select('profile_private', { select: '*', id: `eq.${p.id}` });
  const file = h('input', { type: 'file', accept: 'image/jpeg,image/png,image/webp' });
  const status = h('p', priv?.iqama_path ? 'صورة الإقامة مرفوعة.' : 'لم تُرفع صورة الإقامة بعد.');
  const upload = h('button.btn', { type: 'button', onclick: e => busy(e.currentTarget, async () => {
    const f = file.files[0];
    if (!f) return toast('اختر الصورة أولًا.', 'bad');
    if (f.size > 5 * 1024 * 1024) return toast('الحد الأقصى 5 ميغابايت.', 'bad');
    if (!/^image\/(jpeg|png|webp)$/.test(f.type)) return toast('الصيغ المقبولة: JPG أو PNG أو WebP.', 'bad');
    try {
      const path = `${p.id}/iqama-${Date.now()}.${f.type.split('/')[1]}`;
      await storage.upload('private-docs', path, f);
      // الكتابةُ المباشرةُ في البيانات الخاصة أُغلقت، والدالّةُ تتحقَّق
      //   من أنَّ المسار في مجلَّد صاحبه (فحصٌ أمنيّ ٠١٣٠)
      await db.rpc('set_my_iqama', { p_path: path });
      status.textContent = 'صورة الإقامة مرفوعة.';
      toast('رُفعت الصورة.', 'ok');
    } catch (err) { toast(err.message, 'bad'); }
  }) }, 'رفع الصورة');

  return frame(h('div.card.auth-card.stack',
    h('h2', p.status === 'disabled' ? 'الحساب معطّل' : 'حسابك بانتظار التفعيل'),
    h('p', p.status === 'disabled'
      ? 'عُطّل هذا الحساب. تواصل مع منسق المشروع إن كان ذلك خطأ.'
      : `مرحبًا ${p.full_name}. وصل طلبك وحالته: ${STATUS_LABEL[p.status]}. سيظهر لك ما يُسند إليك فور تفعيل المنسق لحسابك.`),
    p.status === 'pending' && h('fieldset', h('legend', 'صورة الإقامة (اختياري)'), status, h('div.row', file, upload),
      h('p.small.muted', 'لا يطّلع عليها إلا المنسق ومدير المشروع.')),
    h('div.row', h('button.btn', { onclick: () => location.reload() }, 'تحديث الحالة'), h('button.btn', { onclick: () => auth.signOut().then(() => location.assign('/login')) }, 'خروج'))));
}
