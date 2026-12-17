-- =====================================================================
-- ٠١٥١ — استمارةُ التقديم ولوحةُ القرآن (ملاحظات ٥١٣ إلى ٥١٨)
--
--   أ) صفحةُ التقديم تجمع بياناتِ المرحلة الأولى كاملةً: الاسمُ
--      الثلاثيُّ والجنسيةُ والجوّالُ والبريدُ ومدينةُ الإقامة واللغةُ
--      الأمُّ والمؤهَّلُ والعملُ الحاليّ وصورةُ الهوية. وكانت تُؤخَّر
--      إلى ما بعد التفعيل، فصار النظرُ في الطلب على بيِّنةٍ من أوّله.
--
--   ب) ولوحةُ القرآن في شاشة العمل: الآيةُ بالرسم العثمانيِّ، وتحتها
--      التفسيرُ الميسَّر، وترجمتُها المعتمَدةُ باللغة التي يختارها
--      المترجم. فيُدرِج منها ما شاء: الآيةَ كلَّها أو بعضَها، في
--      الموضع الذي حدَّده قبل الفتح.
--
--   ج) والمدرَجُ صار نصًّا عاديًّا يُحرَّر ويُنقَل ويُلوَّن ويُحذَف
--      بعضُه، فلم تعُدِ المقابلةُ في الخادم تطلب التطابقَ حرفًا بحرف،
--      بل تطلب أن يكون المكتوبُ من الأصل وعلى ترتيبه — فيُكشَف
--      التحريفُ ويبقى الاختصارُ مباحًا.
-- =====================================================================

-- ---------------------------------------------------------------------
-- ١) بياناتُ المرحلة الأولى في بيانات العضو الخاصّة
-- ---------------------------------------------------------------------
alter table public.profile_private
  add column if not exists qualification   text,
  add column if not exists occupation      text,
  add column if not exists native_lang_text text;

comment on column public.profile_private.qualification is
  'المؤهَّلُ العلميُّ والتخصُّص كما كتبه المتقدِّم (ملاحظة ٥١٧)';
comment on column public.profile_private.occupation is
  'العملُ الحاليُّ وجهتُه كما كتبه المتقدِّم (ملاحظة ٥١٧)';
comment on column public.profile_private.native_lang_text is
  'اللغةُ الأمُّ كما كتبها المتقدِّم، يقابلها المنسِّقُ بلغات المشروع (ملاحظة ٥١٧)';

-- ---------------------------------------------------------------------
-- ٢) التسجيل: تُحفَظ البياناتُ التسعةُ كما وردت
-- ---------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  v_lang text;
  v_as   text := nullif(trim(m ->> 'applied_as'), '');
  v_type text := nullif(trim(m ->> 'id_type'), '');
  v_name text := nullif(trim(coalesce(m ->> 'full_name', '')), '');
  v_nid  text := nullif(upper(trim(coalesce(m ->> 'national_id', ''))), '');
  v_ph   text := nullif(trim(coalesce(m ->> 'whatsapp', '')), '');
  v_city text := nullif(trim(coalesce(m ->> 'city', '')), '');
  v_nat  text := nullif(trim(coalesce(m ->> 'nationality', '')), '');
  v_res  text := nullif(trim(coalesce(m ->> 'residence', '')), '');
  v_ntv  text := nullif(trim(coalesce(m ->> 'native_lang_text', '')), '');
  v_qual text := nullif(trim(coalesce(m ->> 'qualification', '')), '');
  v_occ  text := nullif(trim(coalesce(m ->> 'occupation', '')), '');
begin
  if not public.registration_open() and not public.is_manager() then
    raise exception 'التسجيل مغلق حاليًّا — راجع إدارة المشروع';
  end if;

  -- مديرُ المشروع يُنشئ حسابًا بالبريد وحدَه، والمتقدِّمُ يأتي ببياناته
  if not public.is_manager() then
    if v_name is null then raise exception 'اكتب اسمك الثلاثيّ كما في الهوية'; end if;
    if v_nid  is null then raise exception 'اكتب رقم الهوية أو الإقامة'; end if;
    if v_ph   is null then raise exception 'اكتب رقم الجوال'; end if;
  end if;

  if v_as is not null and v_as not in ('translator', 'coordinator', 'field') then v_as := null; end if;
  if v_type is null or v_type not in ('national', 'passport') then v_type := 'national'; end if;
  if v_city is not null and v_city not in ('makkah', 'madinah') then v_city := null; end if;

  insert into public.profiles (id, full_name, email, track, city)
  values (new.id, coalesce(v_name, split_part(new.email, '@', 1)), new.email,
          case when v_as = 'field' then 'field' else 'translation' end,
          case when v_as = 'field' then v_city else null end);

  insert into public.profile_private
    (id, whatsapp, nationality, national_id, residence, applied_as, id_type,
     qualification, occupation, native_lang_text)
  values (new.id, v_ph, v_nat, v_nid, v_res, v_as, v_type, v_qual, v_occ, v_ntv);

  for v_lang in select jsonb_array_elements_text(coalesce(m -> 'languages', '[]'::jsonb)) loop
    insert into public.member_languages (member_id, language_code)
    select new.id, v_lang where exists (select 1 from public.languages where code = v_lang and is_active)
    on conflict do nothing;
  end loop;
  return new;
end $$;

-- ---------------------------------------------------------------------
-- ٣) وشاشةُ الفريق ترى البياناتِ الثلاثةَ الجديدة
-- ---------------------------------------------------------------------
drop function if exists public.team_private();
create or replace function public.team_private()
returns table (
  id uuid, whatsapp text, residence text, applied_as text,
  photo_path text, photo_status text, photo_note text, photo_at timestamptz,
  iqama_status text, iqama_note text, iqama_at timestamptz,
  iqama_uploaded_at timestamptz, photo_uploaded_at timestamptz,
  data_status text, data_note text, data_at timestamptz,
  signature_path text, signature_at timestamptz,
  signature_kind text, signature_redo_at timestamptz,
  reminded_at timestamptz, remind_count int,
  qualification text, occupation text, native_lang_text text,
  -- ما لا يُعرَض إلا لمن يملك مفتاحَ الاطّلاع على الهوية
  national_id text, nationality text, iqama_path text,
  id_type text, id_expiry date
) language sql stable security definer set search_path = public as $$
  select pp.id, pp.whatsapp, pp.residence, pp.applied_as,
         pp.photo_path, pp.photo_status, pp.photo_note, pp.photo_at,
         pp.iqama_status, pp.iqama_note, pp.iqama_at,
         pp.iqama_uploaded_at, pp.photo_uploaded_at,
         pp.data_status, pp.data_note, pp.data_at,
         pp.signature_path, pp.signature_at,
         pp.signature_kind, pp.signature_redo_at,
         pp.reminded_at, pp.remind_count,
         pp.qualification, pp.occupation, pp.native_lang_text,
         case when public.is_admin_for('docs_id_view') then pp.national_id end,
         case when public.is_admin_for('docs_id_view') then pp.nationality end,
         case when public.is_admin_for('docs_id_view') then pp.iqama_path end,
         case when public.is_admin_for('docs_id_view') then pp.id_type end,
         case when public.is_admin_for('docs_id_view') then pp.id_expiry end
    from public.profile_private pp
   where public.is_admin() or pp.id = auth.uid()
$$;
grant execute on function public.team_private() to authenticated;

comment on function public.team_private() is
  'بياناتُ الفريق الخاصّة بقدر صلاحية السائل، ومعها بياناتُ التقديم (ملاحظة ٥١٧)';

-- ---------------------------------------------------------------------
-- ٤) بابُ التقديم يُفتَح، ويبقى بيدِ مدير المشروع يغلقه متى شاء
-- ---------------------------------------------------------------------
update public.platform_settings
   set registration_open = true,
       registration_closes_at = null,
       updated_at = now()
 where id;

-- ---------------------------------------------------------------------
-- ٥) التفسيرُ الميسَّر: آيةٌ آيةً، يُحمَّل في الخادم كما حُمِّل المصحف
-- ---------------------------------------------------------------------
create table if not exists public.quran_tafsir (
  sura int not null check (sura between 1 and 114),
  aya  int not null check (aya between 1 and 286),
  text text not null,
  primary key (sura, aya)
);
create table if not exists public.quran_tafsir_edition (
  id        boolean primary key default true check (id),
  title     text not null default 'التفسير الميسَّر',
  source    text,
  loaded_at timestamptz not null default now(),
  ayat      int not null default 0
);

insert into public.quran_tafsir_edition (id) values (true) on conflict (id) do nothing;

alter table public.quran_tafsir enable row level security;
alter table public.quran_tafsir_edition enable row level security;
drop policy if exists "read quran tafsir" on public.quran_tafsir;
create policy "read quran tafsir" on public.quran_tafsir for select
  to authenticated using (true);
drop policy if exists "read quran tafsir edition" on public.quran_tafsir_edition;
create policy "read quran tafsir edition" on public.quran_tafsir_edition for select
  to authenticated using (true);

comment on table public.quran_tafsir is
  'التفسيرُ الميسَّر آيةً آيةً، يُعرَض في لوحة القرآن ولا يُدرَج في المتن (ملاحظة ٥١٨)';

create or replace function public.quran_tafsir_ready()
returns table (title text, source text, ayat int, loaded_at timestamptz)
language sql stable security definer set search_path = public as $$
  select e.title, e.source, e.ayat, e.loaded_at
    from public.quran_tafsir_edition e
   where auth.uid() is not null
$$;
grant execute on function public.quran_tafsir_ready() to authenticated;

create or replace function public.quran_tafsir_count()
returns void language sql security definer set search_path = public as $$
  update public.quran_tafsir_edition
     set ayat = coalesce((select count(*) from public.quran_tafsir), 0),
         loaded_at = now()
   where id
$$;
revoke execute on function public.quran_tafsir_count() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- ٦) الانتقاءُ يردُّ معه التفسيرَ، فتكتمل اللوحةُ بطلبٍ واحد
-- ---------------------------------------------------------------------
drop function if exists public.quran_pick(int, int, int, text, int, text);
create or replace function public.quran_pick(
  p_sura int default null, p_from int default null, p_to int default null,
  p_q text default null, p_limit int default 20, p_lang text default null)
returns table (sura int, aya int, sura_name text, text_uthmani text,
               tr text, tafsir text)
language sql stable security definer set search_path = public as $$
  select a.sura, a.aya, s.name_ar, a.text_uthmani, t.text, f.text
    from public.quran_ayat a
    left join public.quran_suras s on s.sura = a.sura
    left join public.quran_tafsir f on f.sura = a.sura and f.aya = a.aya
    left join public.quran_tr t
           on t.sura = a.sura and t.aya = a.aya
          and t.lang = nullif(btrim(coalesce(p_lang, '')), '')
   where auth.uid() is not null
     and (p_sura is null or a.sura = p_sura)
     and (p_from is null or a.aya >= p_from)
     and (p_to   is null or a.aya <= p_to)
     and (nullif(btrim(coalesce(p_q, '')), '') is null
          or a.text_plain like '%' || public.ar_plain(p_q) || '%')
   order by a.sura, a.aya
   limit least(greatest(coalesce(p_limit, 20), 1), 300)
$$;
grant execute on function public.quran_pick(int, int, int, text, int, text) to authenticated;

comment on function public.quran_pick(int, int, int, text, int, text) is
  'انتقاءُ الآيات ومعها ترجمتُها المعتمَدةُ وتفسيرُها الميسَّر (ملاحظتا ٥٠٢ و٥١٨)';

-- ---------------------------------------------------------------------
-- ٧) المقابلةُ: المكتوبُ من الأصل وعلى ترتيبه — لا حرفًا بحرف
--
--   صار المدرَجُ نصًّا عاديًّا يُحرَّر ويُحذَف بعضُه، فلو طُلب التطابقُ
--   التامُّ لرُدَّ كلُّ اختصارٍ مباح. فالمطلوبُ أن تكون كلماتُ المكتوب
--   كلُّها من كلمات الأصل وعلى ترتيبها فيه: فالحذفُ يمضي، والزيادةُ
--   والتبديلُ والتقديمُ تُكشَف.
-- ---------------------------------------------------------------------
create or replace function public.words_in_order(p_got text, p_src text)
returns boolean language plpgsql immutable set search_path = public as $$
declare
  g text[] := regexp_split_to_array(btrim(coalesce(p_got, '')), '\s+');
  s text[] := regexp_split_to_array(btrim(coalesce(p_src, '')), '\s+');
  i int := 1; j int := 1;
begin
  if array_length(g, 1) is null or btrim(coalesce(p_got, '')) = '' then return true; end if;
  if array_length(s, 1) is null then return false; end if;
  while i <= array_length(g, 1) loop
    while j <= array_length(s, 1) and s[j] <> g[i] loop j := j + 1; end loop;
    if j > array_length(s, 1) then return false; end if;
    i := i + 1; j := j + 1;
  end loop;
  return true;
end $$;
comment on function public.words_in_order(text, text) is
  'هل كلماتُ المكتوب كلُّها من الأصل وعلى ترتيبه (ملاحظة ٥١٩)';

create or replace function public.check_ayat(p_spans jsonb, p_body text default null,
                                             p_min int default 30)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  e jsonb; v_ref text; v_part text; v_s int; v_a1 int; v_a2 int;
  v_src text; v_one text; v_got text; v_bad jsonb := '[]'::jsonb; v_typed jsonb := '[]'::jsonb;
  v_plain text; r record; v_ok boolean;
begin
  if auth.uid() is null then raise exception 'غير مصرح' using errcode = '42501'; end if;
  if (select count(*) from public.quran_ayat) = 0 then
    return jsonb_build_object('ready', false, 'bad', v_bad, 'typed', v_typed);
  end if;

  -- أ) الموسومُ يُقابَل بأصله، ولو جُمعت فيه مُدًى
  if p_spans is not null and jsonb_typeof(p_spans) = 'array' then
    for e in select * from jsonb_array_elements(p_spans) loop
      v_ref := btrim(coalesce(e ->> 'ref', ''));
      if v_ref !~ '^\d{1,3}:\d{1,3}(-\d{1,3})?(,\d{1,3}:\d{1,3}(-\d{1,3})?)*$' then
        v_bad := v_bad || jsonb_build_object('ref', v_ref, 'why', 'مرجعٌ غيرُ صحيح');
        continue;
      end if;
      v_src := '';
      v_ok := true;
      foreach v_part in array string_to_array(v_ref, ',') loop
        v_s  := split_part(v_part, ':', 1)::int;
        v_a1 := split_part(split_part(v_part, ':', 2), '-', 1)::int;
        v_a2 := coalesce(nullif(split_part(split_part(v_part, ':', 2), '-', 2), '')::int, v_a1);
        select string_agg(public.ar_plain(a.text_uthmani), ' ' order by a.aya)
          into v_one from public.quran_ayat a
         where a.sura = v_s and a.aya between v_a1 and v_a2;
        if v_one is null then
          v_bad := v_bad || jsonb_build_object('ref', v_ref, 'why', 'لا آيةَ بهذا المرجع');
          v_ok := false;
          exit;
        end if;
        v_src := btrim(v_src || ' ' || v_one);
      end loop;
      if not v_ok then continue; end if;

      -- والمكتوبُ يُجرَّد من الشكل ومن أرقام الآي وعلاماتها قبل المقابلة
      v_got := public.ar_plain(coalesce(e ->> 'text', ''));
      if not public.words_in_order(v_got, v_src) then
        v_bad := v_bad || jsonb_build_object('ref', v_ref, 'why',
          'النصُّ خولف عن أصله — فيه ما ليس منه أو قُدِّم وأُخِّر');
      end if;
    end loop;
  end if;

  -- ب) المكتوبُ بالأيدي: نصٌّ يطابق آيةً ولم يُوسَم
  v_plain := public.ar_plain(coalesce(p_body, ''));
  if v_plain is not null and length(v_plain) >= greatest(coalesce(p_min, 30), 8) then
    for r in
      select a.sura, a.aya, s.name_ar, a.text_uthmani
        from public.quran_ayat a
        left join public.quran_suras s on s.sura = a.sura
       where length(a.text_plain) >= greatest(coalesce(p_min, 30), 8)
         and position(a.text_plain in v_plain) > 0
       order by length(a.text_plain) desc
       limit 10
    loop
      v_typed := v_typed || jsonb_build_object(
        'ref', r.sura || ':' || r.aya, 'sura', r.name_ar, 'aya', r.aya,
        'text', r.text_uthmani);
    end loop;
  end if;

  return jsonb_build_object('ready', true, 'bad', v_bad, 'typed', v_typed);
end $$;
grant execute on function public.check_ayat(jsonb, text, int) to authenticated;

comment on function public.check_ayat(jsonb, text, int) is
  'مقابلةُ الآيات الموسومة بأصولها: الحذفُ مباحٌ والتحريفُ مكشوف (ملاحظة ٥١٩)';

notify pgrst, 'reload schema';
