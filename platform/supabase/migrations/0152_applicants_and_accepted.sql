-- =====================================================================
-- ٠١٥٢ — المتقدِّمون والمقبولون: بابان لا باب (ملاحظة ٥٢٧)
--
--   كان طلبُ التقديم يُقبَل فيختلط صاحبُه بالفريق من ساعته، فلا يُعرَف
--   من قُبل ولم يُتِمَّ إجراءاته بعد. فصار للطلبات بابان: «المتقدِّمون»
--   لمن لم يُبَتَّ فيه، و«المقبولون» لمن قُبل وينتظر أن يُرسَل إليه
--   رابطُ إتمام الإجراءات ويدخل ويوقِّع ميثاقه. فإذا وقَّع خرج من
--   البابين وصار من الفريق.
--
--   ويُحفَظ وقتُ القبول ووقتُ إرسال الرابط، فيُعرَف من تأخَّر عنه
--   ويُعاد إرسالُه عند الحاجة.
-- =====================================================================

alter table public.profile_private
  add column if not exists accepted_at        timestamptz,
  add column if not exists procedures_sent_at timestamptz;

comment on column public.profile_private.accepted_at is
  'وقتُ قبول المتقدِّم، به يدخل بابَ المقبولين (ملاحظة ٥٢٧)';
comment on column public.profile_private.procedures_sent_at is
  'وقتُ آخر إرسالٍ لرابط إتمام الإجراءات إلى المقبول (ملاحظة ٥٢٧)';

-- ـــ تسجيلُ القبول: يُستدعى بعد تفعيل الحساب
create or replace function public.mark_accepted(p_member uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'قبولُ المتقدِّمين للمنسِّقين' using errcode = '42501';
  end if;
  update public.profile_private
     set accepted_at = coalesce(accepted_at, now())
   where id = p_member;
  if not found then
    insert into public.profile_private (id, accepted_at) values (p_member, now())
    on conflict (id) do update set accepted_at = coalesce(public.profile_private.accepted_at, now());
  end if;
end $$;
grant execute on function public.mark_accepted(uuid) to authenticated;

-- ـــ تسجيلُ إرسال رابط الإجراءات
create or replace function public.mark_procedures_sent(p_member uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'إرسالُ رابط الإجراءات للمنسِّقين' using errcode = '42501';
  end if;
  update public.profile_private set procedures_sent_at = now() where id = p_member;
  if not found then raise exception 'العضو غير موجود'; end if;
end $$;
grant execute on function public.mark_procedures_sent(uuid) to authenticated;

-- ـــ وشاشةُ الفريق ترى الوقتين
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
  accepted_at timestamptz, procedures_sent_at timestamptz,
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
         pp.accepted_at, pp.procedures_sent_at,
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
  'بياناتُ الفريق الخاصّة بقدر صلاحية السائل، ومعها بياناتُ التقديم والقبول (ملاحظتا ٥١٧ و٥٢٧)';

notify pgrst, 'reload schema';
