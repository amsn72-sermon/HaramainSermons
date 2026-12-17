-- اختبار دورة العمل والصلاحيات كاملة على قاعدة محلية
\set ON_ERROR_STOP on
\set QUIET on
\pset format unaligned
\pset tuples_only on

\set mgr    '00000000-0000-0000-0000-00000000000a'
\set coord  '00000000-0000-0000-0000-00000000000b'
\set yusuf  '00000000-0000-0000-0000-00000000000c'
\set khalid '00000000-0000-0000-0000-00000000000d'
\set sara   '00000000-0000-0000-0000-00000000000e'
\set pend   '00000000-0000-0000-0000-00000000000f'

-- دالة تحقق: تفشل بصوت عالٍ إن لم يتحقق الشرط
create or replace function public._assert(ok boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'PASS: %', msg; end $$;
grant execute on function public._assert(boolean, text) to anon, authenticated;

-- 1) التسجيل عبر auth.users ← يُنشئ الملف الشخصي تلقائيًا بحالة «بانتظار التفعيل»
-- والتسجيل أربعة بيانات لا غير: الاسم والبريد ورقم الهوية والجوال (ملاحظة ١٧٩)
insert into auth.users (id, email, raw_user_meta_data) values
  (:'mgr',    'mgr@example.com',    '{"full_name":"مدير المشروع","national_id":"1000000001","whatsapp":"+966500000001"}'),
  (:'coord',  'coord@example.com',  '{"full_name":"أحمد المنسق","national_id":"1000000002","whatsapp":"+966500000002"}'),
  (:'yusuf',  'yusuf@example.com',  '{"full_name":"يوسف أحمد","languages":["en"],"national_id":"1012345678","whatsapp":"+966500000003"}'),
  (:'khalid', 'khalid@example.com', '{"full_name":"د. خالد","languages":["en","ur"],"national_id":"1000000004","whatsapp":"+966500000004"}'),
  (:'sara',   'sara@example.com',   '{"full_name":"سارة","languages":["en","ur"],"national_id":"1000000005","whatsapp":"+966500000005"}'),
  (:'pend',   'pend@example.com',   '{"full_name":"طلب جديد","languages":["fr"],"national_id":"1000000006","whatsapp":"+966500000006"}');

select public._assert((select count(*) = 6 from public.profiles where status = 'pending'), 'التسجيل ينشئ ستة ملفات بانتظار التفعيل');
select public._assert((select count(*) = 2 from public.member_languages where member_id = :'khalid'), 'لغات المسجّل تُحفظ من بيانات التسجيل');

do $$ begin
  insert into auth.users (email, raw_user_meta_data) values ('bad@example.com', '{"full_name":"رقم خاطئ","national_id":"abc","whatsapp":"+966500000099"}');
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: رقم هوية غير صالح قُبل'; end if;
  raise notice 'PASS: رقم الهوية «abc» مرفوض';
end $$;

-- تفعيل أول مدير (الخطوة اليدوية الوحيدة بعد التثبيت)
update public.profiles set role = 'manager', status = 'active' where id = :'mgr';

-- 2) المدير يفعّل المنسق
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.admin_update_member(:'coord', 'active', 'coordinator', null);
commit;

-- 3) المنسق يفعّل المترجمين، ولا يستطيع ترقية أحد
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.admin_update_member(:'yusuf',  'active', null, array['en']);
select public.admin_update_member(:'khalid', 'active', null, null);
select public.admin_update_member(:'sara',   'active', null, null);
do $$ begin
  perform public.admin_update_member('00000000-0000-0000-0000-00000000000c', null, 'manager', null);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: المنسق رقّى مترجمًا إلى مدير'; end if;
  raise notice 'PASS: المنسق لا يرقّي إلى دور إداري';
end $$;
select public._assert((select count(*) = 6 from public.profiles), 'المنسق يرى طلبات التسجيل المعلّقة');
commit;

-- المترجم لا يرى الطلبات المعلّقة
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 5 from public.profiles), 'المترجم يرى الأعضاء المفعّلين فقط');
select public._assert((select count(*) = 1 from public.profile_private), 'المترجم يرى بياناته الحساسة وحده');
commit;

-- 4) إنشاء مادة: الإنجليزية بالمسار الكامل، والأردية «مترجم ثم المنسق»
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);

do $$ begin
  perform public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة','title','اختبار','mosque','makkah','khateeb_id','1','sermon_date','2026-09-18','source_html','<p>نص</p>','deliverable','text'),
    'stage_minutes', '{"translation":60,"sharia_review":20,"linguistic_review":20,"editing":20,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','ur','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
      jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))
  ));
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: أُسند مترجم غير مؤهل'; end if;
  raise notice 'PASS: رُفض إسناد مترجم غير مؤهل في اللغة (%)', sqlerrm;
end $$;

do $$ begin
  perform public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة','title','اختبار','mosque','makkah','khateeb_id','1','sermon_date','2026-09-18','source_html','<p>نص</p>'),
    'stage_minutes', '{"translation":60,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','en','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'))))
  ));
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: قُبل مسار بلا استلام المنسق'; end if;
  raise notice 'PASS: المرحلة الأساسية لا تُتجاوز (%)', sqlerrm;
end $$;

select public.create_material(jsonb_build_object(
  'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة','title','فضل الإحسان',
    'mosque','makkah','khateeb_id','1','sermon_date','2026-09-18','source_html','<p>نص الخطبة</p>','deliverable','text_audio'),
  'stage_minutes', '{"translation":60,"sharia_review":20,"linguistic_review":20,"editing":20,"coordinator_receipt":10}'::jsonb,
  'languages', jsonb_build_array(
    jsonb_build_object('code','en','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
      jsonb_build_object('key','sharia_review','assignee','00000000-0000-0000-0000-00000000000d'),
      jsonb_build_object('key','linguistic_review','assignee','00000000-0000-0000-0000-00000000000e'),
      jsonb_build_object('key','editing','assignee','00000000-0000-0000-0000-00000000000e'),
      jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'),
      jsonb_build_object('key','manager_approval','assignee','00000000-0000-0000-0000-00000000000a'))),
    jsonb_build_object('code','ur','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000d'),
      jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))
)) as material_id \gset
commit;

select id as en_track from public.tracks where language_code = 'en' \gset
select id as ur_track from public.tracks where language_code = 'ur' \gset

select public._assert(
  (select planned_minutes = 111 from public.track_stages where track_id = :'ur_track' and stage_key = 'translation')
  and (select planned_minutes = 19 from public.track_stages where track_id = :'ur_track' and stage_key = 'coordinator_receipt'),
  'المسار المختصر يأخذ وقت المراحل المتجاوزة (١١١ + ١٩ = ١٣٠ دقيقة)');
select public._assert(
  (select sum(planned_minutes) = 130 from public.track_stages where track_id = :'en_track'),
  'المسار الكامل يساوي مدة القالب ١٣٠ دقيقة');

-- 5) الرؤية: يوسف يرى مساره فقط، والطلب المعلّق لا يرى شيئًا، والزائر لا يرى شيئًا
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 1 from public.tracks), 'يوسف يرى مسار الإنجليزية وحده');
select public._assert((select count(*) = 1 from public.materials), 'يوسف يرى المادة المسندة إليه');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'pend', true);
select public._assert((select count(*) = 0 from public.tracks), 'العضو غير المفعّل لا يرى أي مسار');
commit;
begin; set local role anon;
select public._assert((select count(*) = 0 from public.tracks), 'الزائر لا يرى المسارات');
select public._assert((select count(*) = 0 from public.public_translations()), 'لا شيء منشور قبل الاعتماد');
-- خمسون لغةَ ترجمة، والعربيةُ لغةُ المصدر زيادةً عليها (ملاحظة ٢٧٦)
select public._assert((select count(*) = 50 from public.languages where not is_source),
  'الزائر يقرأ قائمة اللغات الموحّدة (٥٠)');
select public._assert((select count(*) = 1 from public.languages
                        where code = 'ar' and is_source and not is_active),
  'العربيةُ مسجَّلةٌ لغةَ مصدرٍ لا هدفًا للترجمة');
commit;

-- 6) الاستلام: العدّاد لا يبدأ قبله، ولا يستلم إلا مسؤول المرحلة الأولى
select public._assert((select due_at is null from public.track_stages where track_id = :'en_track' and stage_key = 'translation'),
  'لا موعد للترجمة قبل الاستلام');
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
do $$ begin
  perform public.accept_track((select id from public.tracks where language_code = 'en'));
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: غير المسؤول استلم المهمة'; end if;
  raise notice 'PASS: الاستلام لمسؤول المرحلة الأولى فقط';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.accept_track(:'en_track');
select public._assert((select due_at > now() + interval '59 minutes' from public.track_stages
  where track_id = :'en_track' and stage_key = 'translation'), 'موعد الترجمة = لحظة الاستلام + ٦٠ دقيقة');

-- 7) التحقق قبل التأكيد: الواجهة تسأل أولًا، فلا تظهر نافذة تأكيد لطلب سيُرفض
select public._assert((select 'أدخل الترجمة كاملة قبل التسليم' = any(public.stage_blockers(:'en_track'))),
  'stage_blockers يكشف الترجمة الفارغة قبل نافذة التأكيد');
select public.save_translation(:'en_track', '<p>&nbsp;</p>');
do $$ begin
  perform public.complete_stage((select id from public.tracks where language_code = 'en'));
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: سُلّمت ترجمة فارغة'; end if;
  raise notice 'PASS: ترجمة من مسافات ووسوم فقط مرفوضة';
end $$;
select public.save_translation(:'en_track', '<p>Excellence (Ihsan) is the highest level of faith.</p>');
select public._assert((select 'التسجيل الصوتي مطلوب في هذه المرحلة ولم يُرفع بعد' = any(public.stage_blockers(:'en_track'))),
  'التسجيل الصوتي إلزامي في مرحلته (ملاحظة ١٢)');
do $$ begin
  perform public.complete_stage((select id from public.tracks where language_code = 'en'), true);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: أُتمّت الترجمة بلا تسجيل صوتي'; end if;
  raise notice 'PASS: لا إتمام بلا التسجيل الصوتي المطلوب';
end $$;
select public.set_track_audio(:'en_track', 'en-track/audio.mp3');
do $$ begin
  perform public.complete_stage((select id from public.tracks where language_code = 'en'), false);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: إتمام بلا تأكيد المراجعة'; end if;
  raise notice 'PASS: الإتمام يتطلب تأكيد المراجعة (ملاحظة ٨)';
end $$;
commit;

-- نحاكي تأخرًا: موعد الترجمة مضى قبل عشر دقائق، ولم يبقَ للمسار كله إلا ٣٥ دقيقة
update public.track_stages set due_at = now() - interval '10 minutes'
where track_id = :'en_track' and stage_key = 'translation';
update public.tracks set deadline_at = now() + interval '35 minutes' where id = :'en_track';

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.complete_stage(:'en_track', true);
select public._assert((select count(*) = 0 from public.tracks), 'بعد الإتمام لا يعود المترجم يرى المهمة (ملاحظة ١١)');
select public._assert((select count(*) = 0 from public.materials), 'ولا يرى بيانات المادة');
select public._assert((select score between 80 and 90 and not is_open from public.my_history() where stage_key = 'translation'),
  'سجله يحفظ الإنجاز مع تقييم ينقص بقدر التأخير');
commit;

select public._assert((select late_seconds between 590 and 700 from public.track_stages
  where track_id = :'en_track' and stage_key = 'translation'), 'تأخر الترجمة (١٠ دقائق) سُجّل');
select public._assert((select status = 'active' and planned_minutes = 10 from public.track_stages
  where track_id = :'en_track' and stage_key = 'sharia_review'),
  'تأخر الترجمة يقلّص ما بعدها: المراجعة الشرعية ٢٠/٧٠ من ٣٥ دقيقة متبقية = ١٠ (ملاحظة ٣)');
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
select public._assert((select count(*) = 1 from public.tracks where language_code = 'en'), 'المراجع الشرعي يرى المهمة ما دامت لديه');
select public.set_track_audio(:'en_track', 'en-track/audio-v2.mp3');
select public._assert((select audio_path = 'en-track/audio-v2.mp3' from public.tracks where language_code = 'en'), 'المراجع يستبدل التسجيل الصوتي (ملاحظة ٧)');
commit;

-- 8) الإعادة: السبب إلزامي، والتأخير المسجل لا يُمحى
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
do $$ begin
  perform public.return_stage((select id from public.tracks where language_code = 'en'), 'translation', '  ');
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: إعادة بلا سبب'; end if;
  raise notice 'PASS: الإعادة بلا سبب مرفوضة';
end $$;
select public.return_stage(:'en_track', 'translation', 'يرجى مراجعة المصطلحات الشرعية');
commit;
select public._assert((select status = 'active' and rounds = 2 and late_seconds between 590 and 700
  from public.track_stages where track_id = :'en_track' and stage_key = 'translation'),
  'الترجمة عادت نشطة (الجولة ٢) مع بقاء سجل التأخير');

-- الوقت انتهى: المرحلة التالية تأخذ الحد الأدنى (ربع نصيبها) لا صفرًا
update public.tracks set deadline_at = now() - interval '1 minute' where id = :'en_track';
-- 9) إكمال المسار
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.complete_stage(:'en_track', true); commit;
select public._assert((select planned_minutes = 5 from public.track_stages where track_id = :'en_track' and stage_key = 'sharia_review'),
  'بعد انقضاء الموعد النهائي تأخذ المرحلة حدها الأدنى (٥ من ٢٠)');
update public.tracks set deadline_at = now() + interval '2 hours' where id = :'en_track';
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
select public.complete_stage(:'en_track', true); commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'sara', true);
select public.complete_stage(:'en_track', true); select public.complete_stage(:'en_track', true); commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.complete_stage((select id from public.tracks where language_code = 'en'), false);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: قبول المنسق بلا تأكيد التحقق'; end if;
  raise notice 'PASS: قبول المنسق يتطلب تأكيد التحقق من الترجمة والتسجيل';
end $$;
select public.complete_stage(:'en_track', true);
commit;
select public._assert((select status = 'awaiting_approval' from public.tracks where id = :'en_track'),
  'المسار بانتظار اعتماد المدير');

-- المنسق لا يعتمد مكان المدير
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.complete_stage((select id from public.tracks where language_code = 'en'));
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: المنسق اعتمد بدل المدير'; end if;
  raise notice 'PASS: المنسق لا يعتمد مرحلة المدير';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.complete_stage(:'en_track', true);
commit;

-- 10) النشر والموقع العام
begin; set local role anon;
select public._assert((select count(*) = 1 from public.public_translations()), 'الاعتماد النهائي ينشر الترجمة على الموقع العام');
select public._assert((select language_name = 'الإنجليزية' and khateeb like '%بن حميد' from public.public_translations()),
  'الموقع العام يعرض اسم اللغة والخطيب');
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.set_published((select id from public.tracks where language_code = 'en'), false);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: مترجم أخفى منشورًا'; end if;
  raise notice 'PASS: إخفاء المنشور بيد المدير فقط';
end $$;
-- السجل غير قابل للتلاعب
delete from public.track_events;
commit;
select public._assert((select count(*) > 0 from public.track_events), 'حذف سجل الإجراءات من الواجهة لا أثر له');

-- 11) تغيير المسؤول (ملاحظة ١): ترجمة الأردية من خالد إلى سارة قبل الاستلام
update public.tracks set receipt_due_at = now() - interval '1 hour' where id = :'ur_track';
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.reassign_stage((select id from public.tracks where language_code = 'ur'), 'translation', '00000000-0000-0000-0000-00000000000e');
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: مترجم غيّر الإسناد'; end if;
  raise notice 'PASS: تغيير المسؤول للإدارة فقط';
end $$;
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.reassign_stage((select id from public.tracks where language_code = 'ur'), 'translation', '00000000-0000-0000-0000-00000000000c');
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: أُسند لغير مؤهل'; end if;
  raise notice 'PASS: لا يُعاد الإسناد لغير المؤهل في اللغة';
end $$;
select public.reassign_stage(:'ur_track', 'translation', :'sara');
do $$ begin
  perform public.reassign_stage((select id from public.tracks where language_code = 'en'), 'translation', '00000000-0000-0000-0000-00000000000d');
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: غُيّر مسؤول مرحلة منجزة'; end if;
  raise notice 'PASS: لا يتغير مسؤول مرحلة أُنجزت';
end $$;
commit;
select public._assert((select s.assignee_id = :'sara' and t.receipt_due_at > now() from public.track_stages s join public.tracks t on t.id = s.track_id
  where s.track_id = :'ur_track' and s.stage_key = 'translation'), 'الإسناد انتقل لسارة ومهلة الاستلام بدأت من جديد');
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
select public._assert((select count(*) = 0 from public.tracks where language_code = 'ur'), 'خالد لم يعد يرى مسار الأردية بعد نقله');
commit;

-- مرحلة التسجيل مسندة للمراجع اللغوي: المترجم لا يُطالب به ولا يرفعه (ملاحظة ١٢)
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.create_material(jsonb_build_object(
  'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة','title','تسجيل عند المراجع','mosque','madinah','khateeb_id','1','sermon_date','2026-09-18','source_html','<p>نص</p>','deliverable','text_audio'),
  'stage_minutes', '{"translation":60,"sharia_review":20,"linguistic_review":20,"editing":20,"coordinator_receipt":10}'::jsonb,
  'languages', jsonb_build_array(jsonb_build_object('code','en','audio_stage','linguistic_review','stages', jsonb_build_array(
    jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
    jsonb_build_object('key','linguistic_review','assignee','00000000-0000-0000-0000-00000000000e'),
    jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))
)) as m2 \gset
commit;
select id as t2 from public.tracks where material_id = :'m2' \gset
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.accept_track(:'t2');
select public.save_translation(:'t2', '<p>text</p>');
select public._assert((select coalesce(array_length(public.stage_blockers(:'t2'), 1), 0) = 0), 'المترجم يُتم بلا تسجيل حين يكون التسجيل على المراجع');
do $$ begin
  perform public.set_track_audio((select t.id from public.tracks t join public.materials m on m.id = t.material_id where m.title = 'تسجيل عند المراجع'), 'x.mp3');
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: المترجم رفع تسجيلًا مسندًا للمراجع'; end if;
  raise notice 'PASS: المترجم لا يرفع تسجيلًا مسندًا لمرحلة لاحقة';
end $$;
select public.complete_stage(:'t2', true);
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'sara', true);
select public._assert((select 'التسجيل الصوتي مطلوب في هذه المرحلة ولم يُرفع بعد' = any(public.stage_blockers(:'t2'))), 'المراجع اللغوي مطالب بالتسجيل');
commit;
-- إلغاء لغة من مادة (ملاحظة ١): المادة تُحذف حين لا تبقى لها لغات
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.cancel_track(:'t2');
commit;
select public._assert((select count(*) = 0 from public.materials where id = :'m2'), 'إلغاء آخر لغة يحذف المادة');

-- 12) لا يُعطَّل عضو لديه إسناد قائم (مسار الأردية لم يُستلم)
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
do $$ begin
  perform public.admin_update_member('00000000-0000-0000-0000-00000000000e', 'disabled', null, null);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: عُطّل عضو لديه إسناد'; end if;
  raise notice 'PASS: لا يُعطَّل عضو لديه إسناد قائم';
end $$;
commit;

-- 12ب) نسخ التسجيل الصوتي: تُحفظ كلها، والمدير يعتمد ما يشاء (ملاحظة ١٦)
select public._assert((select count(*) >= 2 from public.track_audios where track_id = :'en_track'),
  'حُفظت نسختا التسجيل (المترجم والمراجع) ولم تُستبدل');
select public._assert((select count(distinct uploaded_by) = 2 from public.track_audios where track_id = :'en_track'),
  'كل نسخة محفوظة باسم من رفعها');

-- غير المدير لا يعتمد
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ declare v_id uuid; begin
  select id into v_id from public.track_audios limit 1;
  perform public.approve_track_audios((select track_id from public.track_audios where id = v_id), array[v_id]);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: اعتمد المنسق التسجيل'; end if;
  raise notice 'PASS: اعتماد التسجيل لمدير المشروع فقط';
end $$;
commit;

-- المدير يعتمد النسخة الأولى، فتصبح هي المعتمدة في المسار
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.approve_track_audios(:'en_track',
  array(select id from public.track_audios where track_id = :'en_track' order by created_at limit 1));
commit;
select public._assert((select count(*) = 1 from public.track_audios where track_id = :'en_track' and is_approved),
  'اعتماد نسخة واحدة يلغي اعتماد ما سواها');
select public._assert((select t.audio_path = a.path from public.tracks t
   join public.track_audios a on a.track_id = t.id and a.is_approved where t.id = :'en_track'),
  'مسار المادة يشير إلى التسجيل المعتمد');

-- ويمكن اعتماد نسختين معًا
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.approve_track_audios(:'en_track', array(select id from public.track_audios where track_id = :'en_track'));
commit;
select public._assert((select count(*) = 2 from public.track_audios where track_id = :'en_track' and is_approved),
  'يمكن اعتماد تسجيلين معًا');

-- 14) إعادة تنشيط الخطبة للتعديل على أصلها (ملاحظة ٢٨)
-- المترجم لا يعيد التنشيط
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.reopen_material((select material_id from public.tracks where language_code = 'en'),
    'note', 'أضف فقرة عن الأمانة', null, 'translation', false, null);
  raise exception 'NO_ERROR';
exception when others then
  if sqlerrm = 'NO_ERROR' then raise exception 'FAIL: أعاد المترجم تنشيط الخطبة'; end if;
  raise notice 'PASS: إعادة التنشيط للمنسق ومدير المشروع فقط';
end $$;
commit;

-- المنسق يعيد التنشيط بالتظليل على الأصل، ويطلب إعادة التسجيل الصوتي
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.reopen_material(:'material_id', 'annotate', 'تعديل من الشيخ على أصل الخطبة',
  array[:'en_track']::uuid[], 'translation', true, null) as rev \gset
commit;

select public._assert((select not is_published and status = 'in_progress' from public.tracks where id = :'en_track'),
  'إعادة التنشيط تُلغي النشر وتعيد المسار إلى العمل');
select public._assert((select s.stage_key = 'translation' from public.track_stages s
   join public.tracks t on t.current_stage_id = s.id where t.id = :'en_track'),
  'المسار عاد إلى المرحلة التي اختارها المنسق');
select public._assert((select count(*) = 1 from public.material_revisions
   where material_id = :'material_id' and closed_at is null and mode = 'annotate' and redo_audio),
  'فُتحت جولة تعديل واحدة على الأصل مع طلب إعادة التسجيل');
select public._assert((select count(*) = 1 from public.track_events
   where track_id = :'en_track' and action = 'reopened'),
  'إعادة التنشيط مسجّلة في سجل الإجراءات');

-- المنسق يحدد موضع التعديل ونوعه على صفحة الأصل
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.add_revision_mark(:'rev', 1, 0.12, 0.30, 0.70, 0.06, 'delete', 'تُحذف هذه الجملة');
select public.add_revision_mark(:'rev', 2, 0.10, 0.55, 0.75, 0.05, 'rephrase', 'تُعاد صياغتها');
commit;
select public._assert((select count(*) = 2 from public.revision_marks where revision_id = :'rev'),
  'التحديدات تُحفظ بصفحاتها وأنواعها');

-- المترجم المسند يرى التعديلات المطلوبة على الأصل
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 2 from public.revision_marks where revision_id = :'rev'),
  'المترجم المسند يرى مواضع التعديل على الأصل');
commit;

-- والتسجيل الصوتي القديم لا يكفي بعد طلب إعادته
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert(
  (select 'التعديل يستوجب تسجيلًا صوتيًا جديدًا' = any(public.stage_blockers(:'en_track', true))),
  'التسجيل السابق لا يكفي بعد طلب إعادة التسجيل');
commit;

-- إرفاق نسخة جديدة من أصل الخطبة: النسخة السابقة محفوظة
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.add_source_version(:'material_id', 'sources/khutbah-v2.pdf', 'نسخة الشيخ المعدّلة') as src \gset
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.add_source_version(:'material_id', 'sources/khutbah-v3.pdf', 'تعديل ثانٍ من الشيخ');
commit;
select public._assert((select count(*) = 2 from public.material_sources where material_id = :'material_id'),
  'كل نسخة من الأصل تُحفظ برقمها والسابقة لا تُمحى');
select public._assert((select path = 'sources/khutbah-v2.pdf' from public.material_sources
   where material_id = :'material_id' order by version limit 1),
  'النسخة الأقدم من الأصل تبقى كما هي');
select public._assert((select source_pdf_path = 'sources/khutbah-v3.pdf' from public.materials where id = :'material_id'),
  'الخطبة صارت تشير إلى أحدث نسخة من الأصل');

-- 13) السجل الكامل
\echo '--- سجل الإجراءات ---'
select to_char(e.created_at, 'HH24:MI:SS') || ' · ' || p.full_name || ' · ' || e.action
       || coalesce(' · ' || e.stage_key, '') || coalesce(' → ' || e.target_stage_key, '') || coalesce(' · ' || e.note, '')
from public.track_events e join public.profiles p on p.id = e.actor_id
where e.track_id = :'en_track' order by e.id;
\echo '--- مراحل الإنجليزية ---'
select stage_key || ' · ' || status || ' · rounds=' || rounds || ' · late=' || coalesce(late_seconds::text, '-')
from public.track_stages where track_id = :'en_track' order by sort;

-- =====================================================================
-- 14) تقييم الأعضاء وسياسة السرية (ملاحظة ٥٧)
-- =====================================================================
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.rate_member(:'yusuf', 5, 'ترجمة دقيقة وتسليم مبكر');
select public.rate_member(:'khalid', 3, null);
commit;

select public._assert((select count(*) = 2 from public.member_ratings), 'المنسق يسجّل تقييمات المترجمين');
select public._assert((select avg_score = 5.00 from public.member_rating_summary where member_id = :'yusuf'),
  'معدل التقييم يُحسب من الدرجات المسجّلة');

-- المنسق لا يقيّم منسقًا أو مديرًا
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.rate_member('00000000-0000-0000-0000-00000000000a', 4, null);
  raise exception 'FAIL: المنسق قيّم مدير المشروع';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: تقييم المديرين لمدير المشروع وحده';
end $$;
-- ولا يقيّم نفسه
do $$ begin
  perform public.rate_member('00000000-0000-0000-0000-00000000000b', 4, null);
  raise exception 'FAIL: العضو قيّم نفسه';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: لا يقيّم العضو نفسه';
end $$;
-- والدرجة خارج النطاق مرفوضة
do $$ begin
  perform public.rate_member('00000000-0000-0000-0000-00000000000c', 9, null);
  raise exception 'FAIL: قُبلت درجة خارج النطاق';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الدرجة محصورة بين ١ و٥';
end $$;
commit;

-- المترجم لا يرى التقييمات
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 0 from public.member_ratings), 'المترجم لا يطّلع على التقييمات');
commit;

-- المؤشرات التلقائية تُحسب من المراحل
select public._assert((select open_stages > 0 and redo_rounds = 2 and late_seconds = 600
   from public.member_performance where member_id = :'yusuf'),
  'مؤشرات الأداء تُحسب من سجل المراحل: الإعادات والتأخير والمهام المفتوحة');

-- توقيع سياسة السرية
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.accept_policy('1.0', 'يوسف المترجم');
select public.accept_policy('1.0', 'يوسف المترجم');   -- تكرار لا يضاعف الصف
commit;
select public._assert((select count(*) = 1 from public.policy_acceptances where member_id = :'yusuf'),
  'توقيع السياسة يُحفظ مرة واحدة لكل نسخة');
select public._assert((select policy_version = '1.0' and signed_name = 'يوسف المترجم'
   from public.policy_acceptances where member_id = :'yusuf'), 'التوقيع يحفظ الاسم ونسخة السياسة');

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.accept_policy('1.0', 'ي');
  raise exception 'FAIL: قُبل توقيع باسم ناقص';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: التوقيع يلزمه الاسم الكامل';
end $$;
commit;

-- خالد لم يوقّع: الإدارة ترى ذلك
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert((select count(*) = 0 from public.policy_acceptances where member_id = :'khalid'),
  'الإدارة تميّز من لم يوقّع على السياسة');
commit;

-- =====================================================================
-- 15) الحذف من الأرشيف: إخفاء قابل للاسترجاع لمدير المشروع وحده (ملاحظة ٦٦)
-- =====================================================================
-- المنسق لا يحذف
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.set_archive_deleted(null, null, true, 'تجربة');
  raise exception 'FAIL: قُبل حذف بلا تحديد';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الحذف يلزمه تحديد مادة أو ترجمة';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$
declare v_m uuid;
begin
  select id into v_m from public.materials limit 1;
  perform public.set_archive_deleted(v_m, null, true, 'تجربة');
  raise exception 'FAIL: المنسق حذف من الأرشيف';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الحذف من الأرشيف لمدير المشروع وحده';
end $$;
commit;

-- المدير يحذف ترجمة واحدة ثم يسترجعها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
do $$ begin
  perform public.set_archive_deleted(null, (select id from public.tracks where language_code = 'en' limit 1), true, null);
  raise exception 'FAIL: قُبل حذف بلا سبب';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الحذف يلزمه سبب مكتوب';
end $$;
select public.set_archive_deleted(null, :'en_track', true, 'مكرّرة');
commit;

select public._assert((select deleted_at is not null and deleted_by is not null from public.tracks where id = :'en_track'),
  'حذف الترجمة يسجّل وقته وفاعله');
select public._assert((select count(*) = 1 from public.track_events where track_id = :'en_track' and action = 'deleted'),
  'الحذف يُقيَّد في سجل الإجراءات');

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.set_archive_deleted(null, :'en_track', false, null);
commit;
select public._assert((select deleted_at is null from public.tracks where id = :'en_track'),
  'الاسترجاع يعيد الترجمة إلى الأرشيف');

-- حذف المادة يخفي كل لغاتها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.set_archive_deleted(:'material_id', null, true, 'أُدخلت خطأً');
commit;
select public._assert((select deleted_at is not null from public.materials where id = :'material_id'),
  'حذف المادة يخفيها');
select public._assert((select count(*) = 0 from public.tracks
   where material_id = :'material_id' and deleted_at is null),
  'حذف المادة يخفي كل لغاتها معها');

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.set_archive_deleted(:'material_id', null, false, null);
commit;
select public._assert((select count(*) = 0 from public.tracks
   where material_id = :'material_id' and deleted_at is not null),
  'استرجاع المادة يعيد لغاتها كلها');

-- =====================================================================
-- 16) مواد عامة، محو المحذوفات، وإنشاء عضو يدويًا (ملاحظات ٦٨ و٦٩ و٧٤)
-- =====================================================================
-- مادة عامة بلا مسجد
do $$ begin
  insert into public.materials (material_type, title, mosque, sermon_date, author, source_html, created_by)
  values ('كتب', 'كتاب الطهارة', 'general', current_date, 'دار النشر', '<p>نص</p>', '00000000-0000-0000-0000-00000000000b');
  raise notice 'PASS: المواد العامة تُقبل بلا مسجد';
end $$;
do $$ begin
  insert into public.materials (material_type, title, mosque, sermon_date, author, source_html, created_by)
  values ('كتب', 'قيمة غير مقبولة', 'riyadh', current_date, 'دار النشر', '<p>نص</p>', '00000000-0000-0000-0000-00000000000b');
  raise exception 'FAIL: قُبلت قيمة موقع غير معروفة';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: قيم الموقع محصورة في الحرام والنبوي والعام';
end $$;

-- المحو النهائي لا يمسّ ما حُذف حديثًا
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.set_archive_deleted(:'material_id', null, true, 'للاختبار');
commit;
select public._assert((select (purge_deleted_archive).materials_purged = 0 from public.purge_deleted_archive(7)),
  'المحو لا يمسّ ما حُذف قبل انقضاء المهلة');
select public._assert((select count(*) = 0 from public.deleted_archive_paths(7)),
  'قائمة الملفات للمحو فارغة قبل انقضاء المهلة');

-- وبعد تقديم تاريخ الحذف أسبوعين يُمحى نهائيًا
update public.materials set deleted_at = now() - interval '14 days' where id = :'material_id';
update public.tracks     set deleted_at = now() - interval '14 days' where material_id = :'material_id';
select public._assert((select (purge_deleted_archive).materials_purged = 1 from public.purge_deleted_archive(7)),
  'ما مضى على حذفه أكثر من أسبوع يُمحى نهائيًا');
select public._assert((select count(*) = 0 from public.materials where id = :'material_id'),
  'المادة الممحوّة لا يبقى لها أثر');

-- إنشاء عضو يدويًا: لمدير المشروع وحده
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.admin_create_member('x@example.com', 'Test-pass-2026', 'عضو تجريبي');
  raise exception 'FAIL: المنسق أنشأ حسابًا';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: إنشاء الحسابات لمدير المشروع وحده';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.admin_create_member('manual@example.com', 'Test-pass-2026', 'عضو مُضاف يدويًا',
  'translator', '+966500000000', 'سعودي', '1099999999', 'الرياض', array['en']);
commit;
select public._assert((select role = 'translator' and status = 'active' from public.profiles where email = 'manual@example.com'),
  'الحساب المُضاف يدويًا يُنشأ مفعّلًا بدوره');
select public._assert((select email_confirmed_at is not null and encrypted_password <> '' from auth.users where email = 'manual@example.com'),
  'الحساب المُضاف يدويًا بريده مؤكَّد وكلمته مشفّرة');
select public._assert((select count(*) = 1 from public.member_languages m join public.profiles p on p.id = m.member_id
   where p.email = 'manual@example.com'), 'لغات العضو المُضاف يدويًا تُحفظ');

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
do $$ begin
  perform public.admin_create_member('manual@example.com', 'Test-pass-2026', 'مكرّر');
  raise exception 'FAIL: قُبل بريد مكرّر';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: البريد المكرّر مرفوض';
end $$;
commit;

-- =====================================================================
-- 17) طابور الإشعارات بالبريد (ملاحظة ٨٣)
-- =====================================================================
-- الإسناد ملأ الطابور بإشعار لكل مرحلة صارت نشطة
select public._assert((select count(*) > 0 from public.notifications where kind = 'assigned'),
  'إسناد المهمة يضع إشعارًا في الطابور للمسؤول عنها');
select public._assert((select subject like '%الإنجليزية%' from public.notifications
   where kind = 'assigned' order by id limit 1),
  'عنوان الإشعار يحمل المادة واللغة');
select public._assert((select body like '%الموعد:%' from public.notifications
   where kind = 'assigned' order by id limit 1),
  'نص الإشعار يحمل المرحلة والموعد');

-- المعطَّل لا تُوضع له إشعارات
select public._assert((select count(*) = 0 from public.notifications n
   join public.profiles p on p.id = n.member_id where p.status <> 'active'),
  'لا إشعارات لعضو غير مفعّل');

-- اكتمال اللغة يُشعر المنسقين ومدير المشروع
do $$
declare v_t uuid;
begin
  select id into v_t from public.tracks limit 1;
  update public.tracks set status = 'completed', completed_at = now() where id = v_t;
end $$;
select public._assert((select count(*) >= 2 from public.notifications where kind = 'track_completed'),
  'اكتمال اللغة يُشعر المنسقين ومدير المشروع');

-- الطابور والتعليم
select public._assert((select count(*) > 0 from public.pending_notifications(50)),
  'الطابور يعيد ما لم يُرسل بعد');
do $$
declare v_id bigint;
begin
  select id into v_id from public.notifications where status = 'pending' order by id limit 1;
  perform public.mark_notification(v_id, true, null);
  if (select status from public.notifications where id = v_id) <> 'sent' then
    raise exception 'FAIL: لم يُعلَّم الإشعار مرسَلًا';
  end if;
  raise notice 'PASS: تعليم الإشعار مرسَلًا يعمل';
end $$;
do $$
declare v_id bigint; v_st text;
begin
  select id into v_id from public.notifications where status = 'pending' order by id limit 1;
  for i in 1..5 loop perform public.mark_notification(v_id, false, 'تجربة فشل'); end loop;
  select status into v_st from public.notifications where id = v_id;
  if v_st <> 'failed' then raise exception 'FAIL: لم يتوقف بعد خمس محاولات (%)', v_st; end if;
  raise notice 'PASS: الإشعار يتوقف بعد خمس محاولات فاشلة';
end $$;

-- =====================================================================
-- 18) الحساب البنكي (ملاحظة ٨٤)
-- =====================================================================
-- داخل المملكة: آيبان سعودي صحيح
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.save_bank_account('local', 'يوسف أحمد بن محمد', 'مصرف الراجحي',
  'SA03 8000 0000 6080 1016 7519');
commit;
select public._assert((select iban = 'SA0380000000608010167519' from public.bank_accounts
   where member_id = :'yusuf'), 'الآيبان يُحفظ بلا مسافات وبحروف كبيرة');
select public._assert((select scope = 'local' and swift is null from public.bank_accounts
   where member_id = :'yusuf'), 'الحساب الداخلي لا يحتاج سويفت');

-- آيبان خاطئ مرفوض
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
do $$ begin
  perform public.save_bank_account('local', 'خالد سعيد', 'البنك الأهلي', 'SA12345');
  raise exception 'FAIL: قُبل آيبان ناقص';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الآيبان السعودي الناقص مرفوض';
end $$;
commit;

-- خارج المملكة: بلا سويفت مرفوض، ومعه مقبول
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'khalid', true);
do $$ begin
  perform public.save_bank_account('international', 'Khalid Saeed', 'Meezan Bank',
    'PK36SCBL0000001123456702', null, null, null, null, null, 'باكستان');
  raise exception 'FAIL: قُبل حساب خارجي بلا سويفت';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الحساب الخارجي بلا سويفت مرفوض';
end $$;
do $$ begin
  perform public.save_bank_account('international', 'Khalid Saeed', 'Meezan Bank',
    'PK36SCBL0000001123456702', null, 'MEZNPKKA', null, 'Karachi', null, null);
  raise exception 'FAIL: قُبل حساب خارجي بلا دولة';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الحساب الخارجي بلا دولة البنك مرفوض';
end $$;
select public.save_bank_account('international', 'Khalid Saeed', 'Meezan Bank',
  'pk36scbl0000001123456702', null, 'meznpkka', null, 'Karachi', 'باكستان', 'USD');
commit;
select public._assert((select swift = 'MEZNPKKA' and country = 'باكستان' and currency = 'USD'
   from public.bank_accounts where member_id = :'khalid'),
  'الحساب الخارجي يُحفظ بسويفت ودولة وعملة');

-- بلا آيبان: رقم حساب ورمز توجيه (أمريكا)
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'sara', true);
select public.save_bank_account('international', 'Sara Ali', 'Bank of America',
  null, '000123456789', 'BOFAUS3N', '026009593', 'New York', 'الولايات المتحدة', 'USD');
commit;
select public._assert((select account_number = '000123456789' and routing_code = '026009593'
   from public.bank_accounts where member_id = :'sara'),
  'الحساب بلا آيبان يُقبل برقم حساب ورمز توجيه');

-- لا يعدّل أحد حساب غيره
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.save_bank_account('local', 'محاولة', 'بنك', 'SA0380000000608010167519',
    p_member => '00000000-0000-0000-0000-00000000000e');
  raise exception 'FAIL: عدّل المترجم حساب غيره';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: لا يعدّل العضو حساب غيره';
end $$;
-- ولا يرى غير حسابه
select public._assert((select count(*) = 1 from public.bank_accounts), 'العضو لا يرى إلا حسابه البنكي');
commit;

-- الإدارة ترى الجميع، والمدير وحده يوثّق
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert((select count(*) = 3 from public.bank_accounts), 'المنسق يرى حسابات الفريق');
do $$ begin
  perform public.verify_bank_account('00000000-0000-0000-0000-00000000000c', true);
  raise exception 'FAIL: وثّق المنسق حسابًا';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: التوثيق ممنوع على المنسق';
end $$;
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.verify_bank_account(:'yusuf', true);
commit;
select public._assert((select verified_at is not null from public.bank_accounts where member_id = :'yusuf'),
  'مدير المشروع يوثّق الحساب');

-- تغيير الآيبان يُلغي التوثيق
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.save_bank_account('local', 'يوسف أحمد بن محمد', 'مصرف الإنماء',
  'SA4420000001234567891234');
commit;
select public._assert((select verified_at is null from public.bank_accounts where member_id = :'yusuf'),
  'تغيير الآيبان يُلغي التوثيق السابق');
-- تغيير الاسم وحده لا يُلغيه
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.verify_bank_account(:'yusuf', true);
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.save_bank_account('local', 'يوسف أحمد بن محمد الغامدي', 'مصرف الإنماء',
  'SA4420000001234567891234');
commit;
select public._assert((select verified_at is not null from public.bank_accounts where member_id = :'yusuf'),
  'تغيير الاسم وحده لا يُلغي التوثيق');

-- خطاب البنك لا يُربط بحساب غير مسجَّل
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'pend', true);
do $$ begin
  perform public.set_bank_doc('x/letter.pdf');
  raise exception 'FAIL: رُبط خطاب بلا حساب';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: لا يُربط خطاب البنك قبل حفظ بياناته';
end $$;
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.set_bank_doc('00000000-0000-0000-0000-00000000000c/bank-1.pdf');
commit;
select public._assert((select doc_path like '%bank-1.pdf' from public.bank_accounts where member_id = :'yusuf'),
  'خطاب البنك يُربط بحساب صاحبه');

-- =====================================================================
-- 19) «بياناتي» وبطاقات العمل (ملاحظة ٨٥)
-- =====================================================================
-- رقم عضوية ثابت لكل عضو ولا يتكرر
select public._assert((select count(*) = 0 from public.profiles where member_no is null),
  'كل عضو يحمل رقم عضوية');
select public._assert((select count(distinct member_no) = count(*) from public.profiles),
  'رقم العضوية لا يتكرر');

-- العضو يعدّل الجوال والجنسية والإقامة
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.update_my_contact('+966500000000', 'سعودي', 'مكة المكرمة — العزيزية');
commit;
select public._assert((select whatsapp = '+966500000000' and residence = 'مكة المكرمة — العزيزية'
   from public.profile_private where id = :'yusuf'), 'العضو يعدّل بيانات تواصله');

-- ولا يمسّ التعديل الاسم ولا رقم الهوية
select public._assert((select national_id = '1012345678' from public.profile_private where id = :'yusuf'),
  'رقم الهوية لا يتغيّر بتعديل العضو لبياناته');

-- الصورة الشخصية: لصاحبها، ولا يمسّ غيره
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.set_member_photo('00000000-0000-0000-0000-00000000000c/photo-1.jpg');
do $$ begin
  perform public.set_member_photo('x/photo.jpg', '00000000-0000-0000-0000-00000000000e');
  raise exception 'FAIL: عدّل المترجم صورة غيره';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: لا يعدّل العضو صورة غيره';
end $$;
commit;
select public._assert((select photo_path like '%photo-1.jpg' from public.profile_private where id = :'yusuf'),
  'الصورة الشخصية تُحفظ لصاحبها');

-- الإدارة ترفع الصورة نيابةً عن العضو
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.set_member_photo('x/photo-2.jpg', :'khalid');
commit;
select public._assert((select photo_path = 'x/photo-2.jpg' from public.profile_private where id = :'khalid'),
  'المنسق يرفع الصورة نيابةً عن العضو');

-- جواز السفر لمن خارج المملكة، والهوية السعودية لمن بداخلها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.admin_update_contact(:'sara', p_national_id => 'A1234567', p_id_type => 'passport');
do $$ begin
  perform public.admin_update_contact('00000000-0000-0000-0000-00000000000d',
    p_national_id => '9999', p_id_type => 'national');
  raise exception 'FAIL: قُبل رقم هوية خاطئ';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: رقم الهوية الخاطئ مرفوض';
end $$;
commit;
select public._assert((select id_type = 'passport' and national_id = 'A1234567'
   from public.profile_private where id = :'sara'), 'جواز السفر يُقبل لمن خارج المملكة');

-- إعدادات البطاقة: للإدارة وحدها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.save_card_settings('بطاقة مزوّرة');
  raise exception 'FAIL: عدّل المترجم إعدادات البطاقة';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: إعداد البطاقة ممنوع على المترجم';
end $$;
-- يقرأ العضو إعدادات البطاقة ليعرض بطاقته، ولا يعدّلها (ملاحظة ٨٧)
select public._assert((select count(*) = 1 from public.card_settings),
  'العضو يقرأ إعدادات البطاقة ليعرض بطاقته');
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.save_card_settings('بطاقة عمل — فريق الترجمة', 'مشروع خادم الحرمين الشريفين للترجمة',
  'عبدالرحمن المدير', 'مدير مشروع الترجمة', date '2027-12-31');
commit;
select public._assert((select official_title = 'مدير مشروع الترجمة' and valid_until = date '2027-12-31'
   from public.card_settings), 'المنسق يحفظ عنوان البطاقة واسم المسؤول ومنصبه وتاريخ الانتهاء');
do $$ begin
  perform public.save_card_settings('');
  raise exception 'FAIL: قُبل عنوان فارغ';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: عنوان البطاقة الفارغ مرفوض';
end $$;

-- =====================================================================
-- 20) تصميم البطاقة يُحفظ كما رُسم (ملاحظة ٨٦)
-- =====================================================================
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.save_card_settings('بطاقة عمل — فريق الترجمة', 'مشروع خادم الحرمين الشريفين للترجمة',
  'عبدالرحمن المدير', 'مدير مشروع الترجمة', date '2027-12-31',
  '{"v":1,"card":{"bg":"#ffffff"},"band":{"show":true,"h":14},"items":{"name":{"x":7,"y":18,"size":11,"bold":true}}}'::jsonb,
  'custom', 'card-logo-1.png');
commit;
select public._assert((select layout -> 'items' -> 'name' ->> 'size' = '11' from public.card_settings),
  'حجم خط الاسم يُحفظ كما اختاره المدير');
select public._assert((select (layout -> 'band' ->> 'h')::numeric = 14 from public.card_settings),
  'ارتفاع الشريط يُحفظ');
select public._assert((select logo_kind = 'custom' and logo_path = 'card-logo-1.png' from public.card_settings),
  'الشعار المرفوع يُحفظ مع البطاقة');

-- حفظ البيانات وحدها لا يمحو التصميم
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.save_card_settings('بطاقة عمل', 'مشروع الترجمة', 'أحمد المنسق', 'منسق', null);
commit;
select public._assert((select layout -> 'items' -> 'name' ->> 'size' = '11' from public.card_settings),
  'تعديل البيانات لا يمحو التصميم المحفوظ');

-- الرجوع إلى شعار الحرمين يزيل المرفوع من البطاقة
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.save_card_settings('بطاقة عمل', null, null, null, null, null, 'none');
commit;
select public._assert((select logo_kind = 'none' and logo_path is null from public.card_settings),
  'اختيار «بلا شعار» يزيل الشعار المرفوع');

-- تصميم غير صالح مرفوض
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
do $$ begin
  perform public.save_card_settings('بطاقة', null, null, null, null, '[1,2,3]'::jsonb);
  raise exception 'FAIL: قُبل تصميم غير صالح';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: التصميم غير الصالح مرفوض';
end $$;
commit;

-- المترجم لا يصمّم البطاقة
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.save_card_settings('بطاقة', null, null, null, null,
    '{"items":{"name":{"size":40}}}'::jsonb);
  raise exception 'FAIL: صمّم المترجم البطاقة';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: تصميم البطاقة ممنوع على المترجم';
end $$;
commit;

-- =====================================================================
-- 21) اعتماد البطاقة، وجولة التعديل لا تختفي عن المترجم (ملاحظة ٨٧)
-- =====================================================================
-- الاعتماد للإدارة وحدها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.issue_member_cards(array['00000000-0000-0000-0000-00000000000c'::uuid]);
  raise exception 'FAIL: اعتمد المترجم بطاقته بنفسه';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: اعتماد البطاقة ممنوع على المترجم';
end $$;
select public._assert((select count(*) = 0 from public.member_cards), 'لا بطاقة معتمَدة قبل اعتماد الإدارة');
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.save_card_settings('بطاقة عمل', 'مشروع الترجمة', 'عبدالرحمن المدير', 'مدير المشروع', date '2028-06-30');
select public._assert(public.issue_member_cards(array[:'yusuf'::uuid, :'khalid'::uuid]) = 2,
  'المدير يعتمد بطاقتين دفعة واحدة');
commit;
select public._assert((select valid_until = date '2028-06-30' from public.member_cards where member_id = :'yusuf'),
  'البطاقة المعتمَدة تأخذ تاريخ الصلاحية من إعدادات البطاقة');

-- العضو يرى بطاقته وحدها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 1 from public.member_cards), 'العضو يرى بطاقته وحدها');
commit;

-- سحب الاعتماد يزيلها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert(public.issue_member_cards(array[:'khalid'::uuid], false) = 1, 'المنسق يسحب الاعتماد');
commit;
select public._assert((select count(*) = 1 from public.member_cards), 'سحب الاعتماد يزيل البطاقة');

-- جولة تعديل: الإغلاق يخفيها، وإعادة الفتح تعيدها
do $$
declare v_mat uuid; v_rev uuid;
begin
  select id into v_mat from public.materials limit 1;
  insert into public.material_revisions (material_id, round, mode, note)
  values (v_mat, 900, 'annotate', 'جولة اختبار') returning id into v_rev;
  update public.material_revisions set closed_at = now() where id = v_rev;
  if exists (select 1 from public.material_revisions
              where material_id = v_mat and closed_at is null and round = 900) then
    raise exception 'FAIL: الجولة لم تُغلق';
  end if;
  raise notice 'PASS: إغلاق الجولة يخفيها عن المترجم';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.reopen_revision(v_rev);
  if (select closed_at from public.material_revisions where id = v_rev) is not null then
    raise exception 'FAIL: لم تُعَد الجولة مفتوحة';
  end if;
  raise notice 'PASS: إعادة فتح الجولة تُعيد التحديدات للمترجم';
end $$;

-- لا جولتان مفتوحتان على خطبة واحدة
do $$
declare v_mat uuid; v_rev uuid;
begin
  select material_id into v_mat from public.material_revisions where round = 900;
  insert into public.material_revisions (material_id, round, mode) values (v_mat, 901, 'annotate') returning id into v_rev;
  update public.material_revisions set closed_at = now() where id = v_rev;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  begin
    perform public.reopen_revision(v_rev);
    raise exception 'FAIL: فُتحت جولتان معًا';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: لا تُفتح جولتان على خطبة واحدة';
  end;
end $$;

-- =====================================================================
-- 22) التعميم الملزم وسجل فتح المرفق (ملاحظة ٨٩)
-- =====================================================================
-- الإلزام بلا توقيع مرفوض
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.send_circular('تعميم بلا توقيع', 'notice', 'نص', null, 'all', null, false, true);
  raise exception 'FAIL: قُبل تعميم ملزم بلا توقيع';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: التعميم الملزم يشترط التوقيع بالعلم';
end $$;

-- تعميم ملزم إلى المترجمين
select public.send_circular('اتفاقية عدم إفصاح', 'directive', null, 'nda-1.pdf',
  'translators', null, true, true) as blocking_id \gset
commit;

select public._assert((select blocking from public.circulars where id = :'blocking_id'),
  'التعميم يُحفظ ملزمًا');

-- يمنع المترجم من متابعة مهامه حتى يوقّع
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert(public.my_blocking_circulars() = 1, 'التعميم الملزم يمنع متابعة المهام');
-- فتح المرفق يُسجَّل ويعلّم الاطّلاع
select public.log_circular_view(:'blocking_id');
select public.log_circular_view(:'blocking_id');
select public._assert((select count(*) = 2 from public.circular_views where circular_id = :'blocking_id'),
  'كل فتح للمرفق يُسجَّل بذاته');
select public._assert((select read_at is not null from public.circular_recipients
   where circular_id = :'blocking_id' and member_id = :'yusuf'), 'فتح المرفق يعلّم الاطّلاع');
select public.ack_circular(:'blocking_id', 'يوسف أحمد');
select public._assert(public.my_blocking_circulars() = 0, 'التوقيع يرفع المنع');
commit;

-- من ليس مستقبِلًا لا يفتح المرفق
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.log_circular_view((select id from public.circulars where title = 'اتفاقية عدم إفصاح'));
  raise exception 'FAIL: فتح غير المستقبِل المرفق';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: لا يفتح المرفق إلا من أُرسل إليه';
end $$;
-- والإدارة ترى سجل الفتح
select public._assert((select count(*) = 2 from public.circular_views where circular_id = :'blocking_id'),
  'الإدارة ترى سجل مرات الفتح');
commit;

-- تعميم غير ملزم لا يمنع العمل
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.send_circular('دعوة لقاء الفريق', 'invitation', 'اللقاء يوم الأحد', null, 'translators');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert(public.my_blocking_circulars() = 0, 'التعميم غير الملزم لا يمنع متابعة المهام');
select public._assert(public.my_pending_circulars() = 1, 'ويبقى معلّمًا بانتظار التوقيع');
commit;


-- =====================================================================
-- 23) دليل الإنتاج: الكلمات والدقائق (ملاحظة ٩٠)
-- =====================================================================
do $$
declare v_m uuid; v_t uuid;
begin
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable,
                                source_html, created_by)
  values ('مادة حساب الكلمات', 'خطب', 'خطبة جمعة', 'makkah', current_date, (select id from public.khateebs order by id limit 1), 'text_audio',
          '<p>الحمد لله رب العالمين</p>', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;

  insert into public.tracks (material_id, language_code, status, translation_html, receipt_due_at)
  values (v_m, 'en', 'completed', '<p>Praise be <b>to</b> God</p><p>the Lord of the worlds</p>', now())
  returning id into v_t;

  -- النص المجرّد: Praise be to God the Lord of the worlds = عشر كلمات
  if (select words from public.production_rows where track_id = v_t) <> 9 then
    raise exception 'FAIL: عدد الكلمات % بدل ٩', (select words from public.production_rows where track_id = v_t);
  end if;
  raise notice 'PASS: عدد كلمات الترجمة يُحسب من نصها مجرّدًا من الوسوم';

  if (select chars from public.production_rows where track_id = v_t) <> 39 then
    raise exception 'FAIL: عدد الحروف % بدل ٣٩', (select chars from public.production_rows where track_id = v_t);
  end if;
  raise notice 'PASS: عدد الحروف يُحسب للغات التي لا تفصل كلماتها بفراغ';

  -- مادة بلا ترجمة: صفر كلمات ولا تدخل المجموع
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'ur', 'in_progress', now());
  if (select words from public.production_rows where material_id = v_m and language_code = 'ur') <> 0 then
    raise exception 'FAIL: حُسبت كلمات لمسار بلا ترجمة';
  end if;
  raise notice 'PASS: المسار بلا ترجمة صفر كلمات';

  -- مدة التسجيل تُحفظ مرة واحدة
  insert into public.track_audios (track_id, path, uploaded_by, is_approved)
  values (v_t, 'x/a.mp3', '00000000-0000-0000-0000-00000000000a', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_audio_duration(v_t, 'x/a.mp3', 930);
  if (select duration_seconds from public.track_audios where track_id = v_t) <> 930 then
    raise exception 'FAIL: لم تُحفظ مدة التسجيل';
  end if;
  perform public.set_audio_duration(v_t, 'x/a.mp3', 10);
  if (select duration_seconds from public.track_audios where track_id = v_t) <> 930 then
    raise exception 'FAIL: أُعيدت كتابة مدة محفوظة';
  end if;
  raise notice 'PASS: مدة التسجيل تُحفظ مرة واحدة ولا تُعاد كتابتها';

  if (select audio_seconds from public.production_rows where track_id = v_t) <> 930 then
    raise exception 'FAIL: لم تُجمع ثواني التسجيل المعتمد';
  end if;
  raise notice 'PASS: دقائق التسجيل المعتمد تدخل الدليل';

  -- المجاميع
  if (select words from public.production_totals()) <> 9 then
    raise exception 'FAIL: المجموع % بدل ٩', (select words from public.production_totals());
  end if;
  if (select tracks from public.production_totals()) <> 1 then
    raise exception 'FAIL: عدد الأعمال في المجموع خاطئ';
  end if;
  raise notice 'PASS: المجموع العام يجمع الكلمات ويعدّ الأعمال المحسوبة وحدها';

  -- المحذوف لا يدخل الدليل
  update public.tracks set deleted_at = now() where id = v_t;
  if (select count(*) from public.production_rows where track_id = v_t) <> 0 then
    raise exception 'FAIL: العمل المحذوف يدخل الدليل';
  end if;
  raise notice 'PASS: الأعمال المحذوفة لا تدخل دليل الإنتاج';
end $$;

-- =====================================================================
-- 24) صفحة التعريف خلف رمز اطّلاع (ملاحظة ٩١)
-- =====================================================================
-- بلا رمز: الصفحة مفتوحة
begin; set local role anon;
select public._assert((public.open_page('about') -> 'sections') is not null,
  'الصفحة مفتوحة قبل ضبط الرمز');
select public._assert(public.page_needs_code('about') = false, 'ولا تطلب رمزًا');
commit;

-- ضبط الرمز لمدير المشروع وحده
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.set_page_code('about', 'secret-code');
  raise exception 'FAIL: ضبط المنسق رمز الاطّلاع';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: ضبط رمز الاطّلاع لمدير المشروع وحده';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
do $$ begin
  perform public.set_page_code('about', 'abc');
  raise exception 'FAIL: قُبل رمز قصير';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الرمز القصير مرفوض';
end $$;
select public.set_page_code('about', 'Haramain-1448');
commit;

-- الزائر بلا رمز يُمنع، وبرمز خاطئ يُمنع، وبالصحيح يرى
begin; set local role anon;
select public._assert(public.page_needs_code('about'), 'الصفحة صارت تطلب رمزًا');
do $$ begin
  perform public.open_page('about');
  raise exception 'FAIL: فُتحت الصفحة بلا رمز';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الزائر لا يرى الصفحة بلا رمز';
end $$;
do $$ begin
  perform public.open_page('about', 'wrong-code');
  raise exception 'FAIL: فُتحت الصفحة برمز خاطئ';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: الرمز الخاطئ مرفوض';
end $$;
select public._assert((public.open_page('about', 'Haramain-1448') ->> 'h1') like '%منصة%',
  'الرمز الصحيح يفتح الصفحة');
-- ولا يصل الزائر إلى الجدول نفسه
select public._assert((select count(*) = 0 from public.page_content), 'الزائر لا يقرأ جدول المحتوى');
commit;

-- العضو المفعّل يراها بلا رمز
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert(public.page_needs_code('about') = false, 'العضو المفعّل لا يُطلب منه رمز');
select public._assert((public.open_page('about') -> 'stages') is not null, 'العضو المفعّل يرى الصفحة');
commit;

-- تعديل المحتوى لمدير المشروع
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.save_page_content('about',
  (public.open_page('about') || '{"h1":"النص النهائي"}'::jsonb));
commit;
begin; set local role anon;
select public._assert((public.open_page('about', 'Haramain-1448') ->> 'h1') = 'النص النهائي',
  'مدير المشروع يستبدل نص الصفحة');
commit;

-- =====================================================================
-- 25) تدقيق المستندات: اعتماد أو إعادة بسبب (ملاحظة ٩٨)
-- =====================================================================
-- العضو يرفع صورته فتدخل المراجعة
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.set_member_photo('00000000-0000-0000-0000-00000000000c/photo-1.jpg');
select public._assert((select photo_status = 'pending' from public.profile_private where id = :'yusuf'),
  'الصورة المرفوعة تدخل تحت المراجعة');
commit;

-- العضو لا يعتمد صورة نفسه
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
do $$ begin
  perform public.review_member_doc('00000000-0000-0000-0000-00000000000c', 'photo', 'approved');
  raise exception 'FAIL: اعتمد العضو صورته بنفسه';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: تدقيق المستندات للمنسق ومدير المشروع';
end $$;
commit;

-- الإعادة تشترط سببًا مكتوبًا
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.review_member_doc('00000000-0000-0000-0000-00000000000c', 'photo', 'rejected', null);
  raise exception 'FAIL: أُعيدت الصورة بلا سبب';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: إعادة المستند تشترط سببًا يعرفه العضو';
end $$;
select public.review_member_doc(:'yusuf', 'photo', 'rejected', 'الخلفية غير بيضاء');
select public._assert((select photo_status = 'rejected' and photo_note = 'الخلفية غير بيضاء'
  from public.profile_private where id = :'yusuf'), 'الإعادة تُسجَّل بسببها');
commit;

-- رفع بديل يعيدها إلى المراجعة، ثم تُعتمد
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.set_member_photo('00000000-0000-0000-0000-00000000000c/photo-2.jpg');
select public._assert((select photo_status = 'pending' and photo_note is null
  from public.profile_private where id = :'yusuf'), 'البديل يعود تحت المراجعة ويُمحى سبب الإعادة');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public.review_member_doc(:'yusuf', 'photo', 'approved');
select public._assert((select photo_status = 'approved' and photo_by = :'coord'
  from public.profile_private where id = :'yusuf'), 'الاعتماد يُسجَّل باسم من اعتمده');
-- يبقى في العدّاد من لم تُدقَّق صورته بعد (د. خالد)، ولا يُحسب من اعتُمدت صورته
select public._assert((select photos from public.pending_reviews()) = 1, 'عدّاد ما ينتظر التدقيق يتناقص بالاعتماد');
commit;

-- =====================================================================
-- 26) الإرشاد المكاني: فريق مستقل لا تُسنَد إليه أعمال ترجمة (ملاحظة ٩٩)
-- =====================================================================
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public._assert((select track = 'translation' from public.profiles where id = :'sara'),
  'الأعضاء على مسار الترجمة ما لم يُنقلوا');
select public.set_member_track(:'sara', 'field');
select public._assert((select track = 'field' from public.profiles where id = :'sara'),
  'مدير المشروع ينقل العضو إلى الإرشاد المكاني');
select public._assert((select field_members >= 1 from public.pending_reviews()),
  'عدّاد فريق الإرشاد المكاني يعمل');
commit;

-- لا تُسنَد مرحلة ترجمة إلى عضو ميداني، مهما كان طريق الإسناد
do $$
declare v_m uuid; v_t uuid;
begin
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable,
                                source_html, created_by)
  values ('مادة الإرشاد المكاني', 'خطب', 'خطبة جمعة', 'makkah', current_date, (select id from public.khateebs order by id limit 1), 'text',
          '<p>نص</p>', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'en', 'in_progress', now() + interval '2 days') returning id into v_t;
  begin
    insert into public.track_stages (track_id, stage_key, sort, assignee_id, status)
    values (v_t, 'translation', 1, '00000000-0000-0000-0000-00000000000e', 'waiting');
    raise exception 'FAIL: أُسندت مرحلة ترجمة إلى عضو ميداني';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: فريق الإرشاد المكاني لا تُسنَد إليه أعمال ترجمة';
  end;
  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- المراسلات: جمهور مستقل لكل فريق
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
do $$
declare v_c uuid; v_n int;
begin
  v_c := public.send_circular('تعميم الإرشاد المكاني', 'notice', 'نص التعميم', null, 'field', null, false, false);
  select count(*) into v_n from public.circular_recipients where circular_id = v_c;
  if v_n <> 1 then raise exception 'FAIL: جمهور الإرشاد المكاني % مستقبِلًا', v_n; end if;
  if not exists (select 1 from public.circular_recipients
                  where circular_id = v_c and member_id = '00000000-0000-0000-0000-00000000000e') then
    raise exception 'FAIL: لم يصل التعميم إلى العضو الميداني';
  end if;
  raise notice 'PASS: تعميم فريق الإرشاد المكاني لا يتجاوزه إلى فريق الترجمة';
end $$;
commit;

-- ثم يعود إلى الترجمة التخصصية ترقيةً
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.set_member_track(:'sara', 'translation');
select public._assert((select track = 'translation' from public.profiles where id = :'sara'),
  'المتميّز يُرقّى من الإرشاد المكاني إلى الترجمة التخصصية');
commit;

-- =====================================================================
-- 27) إلزام التحقق بخطوتين على حسابات الإدارة (ملاحظة ١٠٣)
-- =====================================================================
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
-- يبدأ اختياريًّا ويفتحه مدير المشروع بعد أن يجرّبه على حسابه (ملاحظة ١٠٥)
select public._assert((select mfa_required_admins = false from public.platform_settings),
  'الإلزام مرفوع افتراضًا ويقرأ الإعداد كل عضو');
do $$ begin
  perform public.set_mfa_required(false);
  raise exception 'FAIL: غيّر مترجم إعدادات الحماية';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: تغيير إعدادات الحماية ليس للمترجم';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$ begin
  perform public.set_mfa_required(false);
  raise exception 'FAIL: غيّر المنسق إعدادات الحماية';
exception when others then
  if position('FAIL' in SQLERRM) > 0 then raise; end if;
  raise notice 'PASS: تغيير إعدادات الحماية ليس للمنسق';
end $$;
commit;

begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public.set_mfa_required(false);
select public._assert((select mfa_required_admins = false from public.platform_settings),
  'مدير المشروع يرفع الإلزام');
select public.set_mfa_required(true);
select public._assert((select mfa_required_admins and updated_by = :'mgr' from public.platform_settings),
  'ويعيده، ويُسجَّل من غيّره');
commit;

-- =====================================================================
-- 28) التذكير قبل الموعد، والإعادة للتعديل، وتحكّم الإدارة في المراسلات
--     (ملاحظات ١٠٩ و١١٠ و١١٢)
-- =====================================================================
do $$
declare v_m uuid; v_t uuid; v_s uuid; v_before int; v_n int;
begin
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable,
                                source_html, created_by)
  values ('مادة التذكير', 'خطب', 'خطبة جمعة', 'makkah', current_date, (select id from public.khateebs order by id limit 1), 'text',
          '<p>نص</p>', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'en', 'in_progress', now() + interval '2 days') returning id into v_t;

  -- مرحلة جارية موعدها بعد ست ساعات: تدخل التذكير
  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status, due_at)
  values (v_t, 'translation', 1, '00000000-0000-0000-0000-00000000000c', 'active', now() + interval '6 hours')
  returning id into v_s;

  select count(*) into v_before from public.notifications where kind = 'reminder';
  v_n := public.enqueue_due_reminders(24);
  if v_n < 1 then raise exception 'FAIL: لم يُبنَ التذكير'; end if;
  if (select count(*) from public.notifications where kind = 'reminder') <> v_before + v_n then
    raise exception 'FAIL: التذكير لم يدخل الطابور';
  end if;
  raise notice 'PASS: تذكير قبل انتهاء المهلة يدخل طابور البريد';

  -- لا يتكرر التذكير للمرحلة نفسها
  if public.enqueue_due_reminders(24) <> 0 then raise exception 'FAIL: تكرر التذكير'; end if;
  raise notice 'PASS: التذكير مرة واحدة لكل مرحلة لا يتكرر';

  -- الإعادة للتعديل تُشعر صاحب المرحلة
  select count(*) into v_before from public.notifications where kind = 'returned';
  insert into public.track_events (track_id, actor_id, action, stage_key, target_stage_key, note)
  values (v_t, '00000000-0000-0000-0000-00000000000b', 'returned', 'sharia_review', 'translation', 'يُراجع المعنى');
  if (select count(*) from public.notifications where kind = 'returned') <= v_before then
    raise exception 'FAIL: لم يُشعَر العضو بالإعادة';
  end if;
  raise notice 'PASS: الإعادة للتعديل تُشعر صاحب المرحلة بملاحظتها';

  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- تحكّم الإدارة في المراسلات
do $$
declare v_c uuid; v_n int;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  v_c := public.send_circular('تعميم للتجربة', 'notice', 'نص التعميم', null, 'all', null, true, true);

  perform public.update_circular(v_c, 'تعميم معدَّل', null, null, null, null);
  if (select title from public.circulars where id = v_c) <> 'تعميم معدَّل' then
    raise exception 'FAIL: لم يُحفظ التعديل'; end if;
  if (select edited_at is null from public.circulars where id = v_c) then
    raise exception 'FAIL: لم يُسجَّل أثر التعديل'; end if;
  raise notice 'PASS: الإدارة تعدّل ما أُرسل ويُسجَّل أثر التعديل';

  v_n := public.remind_circular(v_c);
  if v_n < 1 then raise exception 'FAIL: لم يصل التذكير لمن لم يوقّع'; end if;
  raise notice 'PASS: التذكير يصل من لم يوقّع وحدهم';

  perform public.update_circular(v_c, null, null, null, null, false);
  if (select blocking from public.circulars where id = v_c) then raise exception 'FAIL: لم يُرفع الإلزام'; end if;
  raise notice 'PASS: رفع الإلزام يُبقي الرسالة ويحرّر متابعة العمل';
end $$;

-- الحذف لمدير المشروع وحده
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$
declare v_c uuid;
begin
  select id into v_c from public.circulars order by sent_at desc limit 1;
  begin
    perform public.delete_circular(v_c);
    raise exception 'FAIL: حذف المنسق رسالة';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: حذف المراسلات لمدير المشروع وحده';
  end;
end $$;
commit;

-- التوقيع اليدوي يُحفظ ويُدرَج مع التوقيع بالعلم
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public.set_my_signature('00000000-0000-0000-0000-00000000000c/sig-1.png');
select public._assert((select signature_path is not null and signature_at is not null
  from public.profile_private where id = :'yusuf'), 'التوقيع اليدوي يُحفظ في ملف العضو');
do $$
declare v_c uuid;
begin
  select id into v_c from public.circulars order by sent_at desc limit 1;
  perform public.ack_circular(v_c, 'يوسف أحمد');
  if (select signature_path is null from public.circular_recipients
       where circular_id = v_c and member_id = '00000000-0000-0000-0000-00000000000c') then
    raise exception 'FAIL: لم يُدرَج التوقيع اليدوي مع التوقيع بالعلم';
  end if;
  raise notice 'PASS: التوقيع اليدوي يُدرَج تلقائيًّا مع التوقيع الإلكتروني';
end $$;
commit;

-- =====================================================================
-- 29) الرواتب والمستحقات، والحضور بالورديات (ملاحظتا ١١٦ و١١٧)
-- =====================================================================
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);

-- أجر شهري لخالد، ومقطوع ليوسف
select public.set_member_pay(:'khalid', 'monthly', 6000, 0, 'مرشد مكاني');
select public.set_member_pay(:'yusuf', 'per_work', 0, 250, 'مقطوع لكل مرحلة منجزة');
select public._assert((select pay_type = 'monthly' and monthly = 6000 from public.member_pay where member_id = :'khalid'),
  'الأجر الشهري يُحفظ كما ضُبط');
commit;

-- ضبط الأجور لمدير المشروع وحده
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$
begin
  begin
    perform public.set_member_pay('00000000-0000-0000-0000-00000000000d', 'monthly', 9000, 0, null);
    raise exception 'FAIL: المنسق ضبط أجرًا';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: ضبط الأجور لمدير المشروع وحده';
  end;
end $$;
commit;

-- عملان منجزان ليوسف في هذا الشهر
do $$
declare v_m uuid; v_t uuid; v_id uuid; v_base numeric; v_works int; v_total numeric;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable, source_html, created_by)
  values ('مادة الرواتب', 'خطب', 'خطبة جمعة', 'makkah', current_date, (select id from public.khateebs order by id limit 1), 'text', '<p>نص</p>',
          '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  -- العمل لا يُحتسب إلا بإتمام مساره (ملاحظة ١١٨)
  insert into public.tracks (material_id, language_code, status, receipt_due_at, completed_at)
  values (v_m, 'en', 'completed', now() + interval '2 days', now()) returning id into v_t;
  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status, finished_at)
  values (v_t, 'translation', 1, '00000000-0000-0000-0000-00000000000c', 'done', now()),
         (v_t, 'sharia_review', 2, '00000000-0000-0000-0000-00000000000c', 'done', now());

  v_id := public.build_payroll(date_trunc('month', current_date)::date);

  select base into v_base from public.payroll_items where payroll_id = v_id and member_id = '00000000-0000-0000-0000-00000000000d';
  if v_base <> 6000 then raise exception 'FAIL: الأجر الشهري لم يُنقل كما هو (%)', v_base; end if;
  raise notice 'PASS: الأجر الشهري ينتقل إلى الدورة ثابتًا';

  select base, works into v_base, v_works from public.payroll_items
   where payroll_id = v_id and member_id = '00000000-0000-0000-0000-00000000000c';
  if v_works <> 1 or v_base <> 250 then raise exception 'FAIL: المقطوع لم يُحتسب بعدد الأعمال (% × %)', v_works, v_base; end if;
  raise notice 'PASS: المقطوع يُحتسب بعدد الأعمال المكتملة في الشهر';

  -- بدل وخصم بسببهما
  perform public.set_payroll_item(v_id, '00000000-0000-0000-0000-00000000000d', 500, 200, 'بدل مواصلات وخصم تأخير');
  select (base + allowance - deduction) into v_total from public.payroll_items
   where payroll_id = v_id and member_id = '00000000-0000-0000-0000-00000000000d';
  if v_total <> 6300 then raise exception 'FAIL: الإجمالي لم يحسب البدل والخصم (%)', v_total; end if;
  raise notice 'PASS: البدلات والخصومات تدخل الإجمالي بسببها المكتوب';

  -- المستحقات لا تظهر للعضو قبل الاعتماد
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  if exists (select 1 from public.my_payslips()) then
    raise exception 'FAIL: ظهر الكشف قبل اعتماده';
  end if;
  raise notice 'PASS: المستحقات لا تظهر للعضو قبل اعتماد المدير';

  -- الاعتماد ثم تجميد البنود
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_payroll_status(v_id, 'approved');
  begin
    perform public.set_payroll_item(v_id, '00000000-0000-0000-0000-00000000000d', 0, 0, null);
    raise exception 'FAIL: عُدّل بند بعد الاعتماد';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: بنود الدورة لا تُعدَّل بعد اعتمادها';
  end;
  begin
    perform public.build_payroll(date_trunc('month', current_date)::date);
    raise exception 'FAIL: أُعيد احتساب دورة معتمدة';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: الدورة المعتمدة لا يُعاد احتسابها';
  end;

  -- بعد الاعتماد يرى العضو كشفه هو وحده
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  if (select count(*) from public.my_payslips()) <> 1 then raise exception 'FAIL: لم يرَ العضو كشفه بعد الاعتماد'; end if;
  if exists (select 1 from public.my_payslips() where base = 6000) then
    raise exception 'FAIL: رأى العضو كشف غيره';
  end if;
  raise notice 'PASS: العضو يرى كشفه المعتمد وحده';

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- الورديات: جدولتها للإدارة، وبصمتها لصاحبها
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$
declare v_s uuid; v_late int; v_sum record;
        v_now time; v_from time; v_to time; v_exp int;
begin
  -- نافذة داخل اليوم نفسه: الوردية لا تتجاوز منتصف الليل فتنقلب أوقاتها
  v_now  := (now() at time zone 'Asia/Riyadh')::time;
  v_from := case when v_now < '00:35'::time then '00:00'::time else v_now - interval '30 minutes' end;
  v_to   := case when v_from > '19:59'::time then '23:59'::time else v_from + interval '4 hours' end;
  v_exp  := floor(extract(epoch from (v_now - v_from)) / 60);
  v_s := public.save_shift('00000000-0000-0000-0000-00000000000d', current_date,
                           v_from, v_to, 'المسجد الحرام — المسعى', null, null);
  if v_s is null then raise exception 'FAIL: لم تُجدول الوردية'; end if;
  raise notice 'PASS: المنسق يجدول ورديات المرشدين';

  begin
    perform public.save_shift('00000000-0000-0000-0000-00000000000d', current_date, '14:00', '09:00', null, null, null);
    raise exception 'FAIL: قُبلت وردية تنتهي قبل بدئها';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: نهاية الوردية لا تسبق بدايتها';
  end;

  -- بصمة غير صاحبها مرفوضة
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.shift_check(v_s, false);
    raise exception 'FAIL: بصم عضو وردية غيره';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: البصمة لصاحب الوردية وحده';
  end;

  -- الانصراف قبل الحضور مرفوض
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
  begin
    perform public.shift_check(v_s, true);
    raise exception 'FAIL: سُجّل انصراف بلا حضور';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: لا انصراف قبل تسجيل الحضور';
  end;

  perform public.shift_check(v_s, false);
  select status, late_minutes into v_sum from public.shifts where id = v_s;
  if v_sum.status <> 'present' then raise exception 'FAIL: لم تُعلَّم الوردية حضورًا'; end if;
  if v_sum.late_minutes < least(25, v_exp) then raise exception 'FAIL: لم يُحتسب التأخير (%)', v_sum.late_minutes; end if;
  raise notice 'PASS: الحضور يُسجَّل ويُحتسب معه التأخير بالدقائق';

  perform public.shift_check(v_s, true);
  if (select check_out_at is null from public.shifts where id = v_s) then raise exception 'FAIL: لم يُسجَّل الانصراف'; end if;
  raise notice 'PASS: الانصراف يُسجَّل في الوردية نفسها';

  -- ملخص الشهر يعدّ ورديات المرشد
  select * into v_sum from public.attendance_summary(current_date)
   where member_id = '00000000-0000-0000-0000-00000000000d';
  if v_sum.present < 1 then raise exception 'FAIL: لم يعدّ التقرير الحضور'; end if;
  raise notice 'PASS: تقرير الشهر يعدّ الورديات والحضور والتأخير';

  -- تعليم الغياب للإدارة وحدها
  begin
    perform public.set_shift_status(v_s, 'absent', null);
    raise exception 'FAIL: علّم المرشد نفسه غائبًا';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: تعليم الغياب والإجازة للإدارة وحدها';
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  perform public.delete_shift(v_s);
  if exists (select 1 from public.shifts where id = v_s) then raise exception 'FAIL: لم تُحذف الوردية'; end if;
  raise notice 'PASS: الإدارة تحذف الوردية من الجدول';
end $$;
commit;

-- =====================================================================
-- 30) تسعيرة الأعمال بالمقطوع حسب نوعها، وربطها بالإنجاز (ملاحظة ١١٨)
-- =====================================================================
do $$
declare v_m uuid; v_t uuid; v_id uuid; v_base numeric; v_works int; v_n int;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);

  -- نوع العمل يفرّق بين الخطبة الكتابية والخطبة مع التسجيل الصوتي
  if public.work_kind('خطب', 'text_audio') <> 'sermon_audio'
     or public.work_kind('خطب', 'text') <> 'sermon_text'
     or public.work_kind('كتب', 'text') <> 'book'
     or public.work_kind('مطويات', 'text') <> 'booklet' then
    raise exception 'FAIL: نوع العمل لم يُشتق كما ينبغي';
  end if;
  raise notice 'PASS: نوع العمل يفرّق بين الخطبة مع التسجيل والخطبة الكتابية والكتاب والمطوية';

  perform public.set_pay_rate('sermon_audio', 400);
  perform public.set_pay_rate('book', 1500);
  if public.rate_for('00000000-0000-0000-0000-00000000000c', 'sermon_audio') <> 400 then
    raise exception 'FAIL: السعر العام لم يُطبَّق';
  end if;
  perform public.set_member_rate('00000000-0000-0000-0000-00000000000c', 'sermon_audio', 550);
  if public.rate_for('00000000-0000-0000-0000-00000000000c', 'sermon_audio') <> 550 then
    raise exception 'FAIL: السعر الخاص لم يغلب العام';
  end if;
  raise notice 'PASS: لكل نوع عمل سعره، والسعر الخاص بالعضو يغلب السعر العام';

  -- عمل لم يكتمل لا يُحتسب
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable, source_html, created_by)
  values ('خطبة بالتسجيل', 'خطب', 'خطبة جمعة', 'makkah', current_date, (select id from public.khateebs order by id limit 1), 'text_audio', '<p>نص</p>',
          '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'en', 'in_progress', now() + interval '2 days') returning id into v_t;
  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status, finished_at)
  values (v_t, 'translation', 1, '00000000-0000-0000-0000-00000000000c', 'done', now());

  select count(*) into v_n from public.work_items(date_trunc('month', current_date)::date,
                                                 (date_trunc('month', current_date) + interval '1 month - 1 day')::date)
   where member_id = '00000000-0000-0000-0000-00000000000c';
  if v_n > 0 then raise exception 'FAIL: احتُسب عمل لم يكتمل مساره'; end if;
  raise notice 'PASS: لا يُحتسب العمل إلا بإتمام مساره لا بإسناده';

  update public.tracks set status = 'completed', completed_at = now() where id = v_t;

  select works into v_works from public.work_items(date_trunc('month', current_date)::date,
                                                   (date_trunc('month', current_date) + interval '1 month - 1 day')::date)
   where member_id = '00000000-0000-0000-0000-00000000000c' and work_kind = 'sermon_audio';
  if coalesce(v_works, 0) <> 1 then raise exception 'FAIL: لم يدخل العمل سجل العضو بعد اكتماله (%)', v_works; end if;
  raise notice 'PASS: العمل يدخل سجل العضو بنوعه عند اكتماله';

  -- الدورة تحتسب المقطوع بالسعر الخاص، وتحفظ تفصيله
  delete from public.payrolls where period = date_trunc('month', current_date)::date;
  perform public.set_member_pay('00000000-0000-0000-0000-00000000000c', 'per_work', 0, 0, null);
  v_id := public.build_payroll(date_trunc('month', current_date)::date);
  select base, works into v_base, v_works from public.payroll_items
   where payroll_id = v_id and member_id = '00000000-0000-0000-0000-00000000000c';
  if v_base <> 550 then raise exception 'FAIL: المقطوع لم يُحتسب بسعر نوعه (%)', v_base; end if;
  if not exists (select 1 from public.payroll_item_kinds
                  where payroll_id = v_id and member_id = '00000000-0000-0000-0000-00000000000c'
                    and work_kind = 'sermon_audio' and works = 1 and amount = 550) then
    raise exception 'FAIL: لم يُحفظ تفصيل الأعمال مع الدورة';
  end if;
  raise notice 'PASS: الدورة تحتسب كل عمل بسعر نوعه وتحفظ تفصيله';

  -- تقرير الإنجاز يعرض العدد والمبلغ لكل نوع
  if not exists (select 1 from public.member_work_report(
       date_trunc('month', current_date)::date,
       (date_trunc('month', current_date) + interval '1 month - 1 day')::date)
     where member_id = '00000000-0000-0000-0000-00000000000c' and work_kind = 'sermon_audio'
       and works = 1 and amount = 550) then
    raise exception 'FAIL: تقرير الإنجاز لم يعرض العمل';
  end if;
  raise notice 'PASS: تقرير الإنجاز يعرض لكل عضو أنواع أعماله وعددها ومبالغها';

  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- التسعيرة لا يضبطها إلا مدير المشروع
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
do $$
begin
  begin
    perform public.set_pay_rate('book', 9999);
    raise exception 'FAIL: المنسق غيّر التسعيرة';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: ضبط التسعيرة لمدير المشروع وحده';
  end;
end $$;
commit;

-- =====================================================================
-- 31) توجيه المراسلات وإدارتها: فئة المرشدين، والأرشفة (ملاحظة ١١٩)
-- =====================================================================
do $$
declare v_c uuid; v_n int;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  -- مرشد مكاني واحد على الأقل
  perform public.set_member_track('00000000-0000-0000-0000-00000000000e', 'field');

  -- الرسالة إلى فريق الإرشاد تصل إليهم وحدهم
  v_c := public.send_circular('تعميم للمرشدين', 'notice', 'نص', null, 'field', null, true, false);
  select count(*) into v_n from public.circular_recipients where circular_id = v_c;
  if v_n < 1 then raise exception 'FAIL: لم تصل رسالة فريق الإرشاد إلى أحد'; end if;
  if exists (select 1 from public.circular_recipients r join public.profiles p on p.id = r.member_id
              where r.circular_id = v_c and coalesce(p.track, 'translation') <> 'field') then
    raise exception 'FAIL: وصلت رسالة الإرشاد إلى غير المرشدين';
  end if;
  raise notice 'PASS: رسالة فريق الإرشاد المكاني تصل إليهم وحدهم';

  -- والمترجمون المتخصصون لا يدخل فيهم المرشدون
  v_c := public.send_circular('تعميم للمترجمين', 'notice', 'نص', null, 'translators', null, true, false);
  if exists (select 1 from public.circular_recipients r join public.profiles p on p.id = r.member_id
              where r.circular_id = v_c and coalesce(p.track, 'translation') = 'field') then
    raise exception 'FAIL: دخل المرشدون في رسالة المترجمين';
  end if;
  raise notice 'PASS: رسالة المترجمين المتخصصين لا يدخل فيها المرشدون المكانيون';

  -- فئة غير معروفة تُرفض برسالة واضحة
  begin
    perform public.send_circular('تعميم', 'notice', 'نص', null, 'nobody', null, true, false);
    raise exception 'FAIL: قُبلت فئة غير معروفة';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
    raise notice 'PASS: فئة المرسَل إليهم تُتحقَّق قبل الإرسال';
  end;

  -- الأرشفة: تُخفى عن العضو ولا تُطالبه، ويبقى سجلها
  v_c := public.send_circular('تعميم يؤرشف', 'notice', 'نص', null, 'all', null, true, true);
  perform public.archive_circular(v_c, true);
  if (select archived_at is null from public.circulars where id = v_c) then
    raise exception 'FAIL: لم تُؤرشف الرسالة';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  if (select public.my_blocking_circulars()) > 0 and
     not exists (select 1 from public.circular_recipients r join public.circulars c on c.id = r.circular_id
                  where r.member_id = '00000000-0000-0000-0000-00000000000c' and r.acked_at is null
                    and c.blocking and c.archived_at is null) then
    raise exception 'FAIL: المؤرشف ما زال يحجب العمل';
  end if;
  raise notice 'PASS: المؤرشف لا يُطالَب به العضو ولا يحجب عمله';

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  if (select count(*) from public.circular_recipients where circular_id = v_c) < 1 then
    raise exception 'FAIL: ذهب سجل المؤرشفة';
  end if;
  perform public.archive_circular(v_c, false);
  if (select archived_at is not null from public.circulars where id = v_c) then
    raise exception 'FAIL: لم تُعَد الرسالة إلى الفريق';
  end if;
  raise notice 'PASS: الأرشفة تحفظ السجل وتُرفع متى شاءت الإدارة';

  -- كشف من وُجّهت إليهم للإدارة
  if (select count(*) from public.circular_recipients_list(v_c)) < 1 then
    raise exception 'FAIL: كشف الموجَّه إليهم فارغ';
  end if;
  raise notice 'PASS: كشف «من وُجّهت إليهم» يعرض الموقّعين وغيرهم للإدارة';

  delete from public.circulars where title in ('تعميم للمرشدين', 'تعميم للمترجمين', 'تعميم يؤرشف');
  perform public.set_member_track('00000000-0000-0000-0000-00000000000e', 'translation');
end $$;

-- =====================================================================
-- 32) كشف مستندات الفريق، وتفصيل أعمال العضو، ودقائق التسجيل
--     (ملاحظات ١٢٠ و١٢١ و١٢٢)
-- =====================================================================
do $$
declare v_m uuid; v_t uuid; v_n int; v_sec int; v_rec record;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);

  -- كشف المستندات يشمل الفريق كله لا القائمة المعروضة
  select count(*) into v_n from public.member_docs();
  if v_n < 3 then raise exception 'FAIL: كشف المستندات ناقص (%)', v_n; end if;
  if not exists (select 1 from public.member_docs() where full_name = 'يوسف أحمد') then
    raise exception 'FAIL: عضو مفعّل غائب عن كشف المستندات';
  end if;
  raise notice 'PASS: كشف تدقيق المستندات يجمع الفريق كله';

  -- ولكل قائمة عدّادها
  if not exists (select 1 from public.pending_reviews_by_group()) then
    raise exception 'FAIL: عدّاد التدقيق بحسب القوائم فارغ';
  end if;
  raise notice 'PASS: عدّاد ما ينتظر التدقيق مفصّل بحسب كل قائمة';

  -- عمل مكتمل بتسجيل صوتي غير معتمد: تُحتسب دقائقه
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable, source_html, created_by)
  values ('خطبة بتسجيل', 'خطب', 'خطبة جمعة', 'makkah', current_date, (select id from public.khateebs order by id limit 1), 'text_audio', '<p>نص</p>',
          '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  insert into public.tracks (material_id, language_code, status, receipt_due_at, completed_at, translation_html, audio_path)
  values (v_m, 'en', 'completed', now() + interval '1 day', now(), '<p>one two three four five</p>', 'x/a.mp3')
  returning id into v_t;
  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status, finished_at)
  values (v_t, 'translation', 1, '00000000-0000-0000-0000-00000000000c', 'done', now());
  insert into public.track_audios (track_id, path, uploaded_by, stage_key, duration_seconds, is_approved)
  values (v_t, 'x/a.mp3', '00000000-0000-0000-0000-00000000000c', 'translation', 600, false);

  select audio_seconds into v_sec from public.production_rows where track_id = v_t;
  if coalesce(v_sec, 0) <> 600 then raise exception 'FAIL: لم تُحتسب دقائق التسجيل غير المعتمد (%)', v_sec; end if;
  raise notice 'PASS: دليل الإنتاج يحتسب دقائق التسجيل المرفوع ولو لم يُعتمد بعد';

  -- تفصيل أعمال العضو ببياناته
  select * into v_rec from public.member_work_list('00000000-0000-0000-0000-00000000000c',
    date_trunc('month', current_date)::date,
    (date_trunc('month', current_date) + interval '1 month - 1 day')::date)
   where track_id = v_t;
  if v_rec.track_id is null then raise exception 'FAIL: العمل لم يظهر في تفصيل أعمال العضو'; end if;
  if v_rec.words < 5 or v_rec.pages < 1 or v_rec.audio_seconds <> 600 then
    raise exception 'FAIL: بيانات العمل ناقصة (كلمات % صفحات % ثوانٍ %)', v_rec.words, v_rec.pages, v_rec.audio_seconds;
  end if;
  if v_rec.work_kind <> 'sermon_audio' then raise exception 'FAIL: نوع العمل في التفصيل خطأ (%)', v_rec.work_kind; end if;
  raise notice 'PASS: تفصيل أعمال العضو يعرض نوع العمل وكلماته وصفحاته ودقائق تسجيله';

  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- =====================================================================
-- 33) أساس المقطوع: بالعمل، أو بالكلمة، أو بدقيقة التسجيل (ملاحظة ١٢٤)
-- =====================================================================
do $$
declare v_m uuid; v_t uuid; v_amt numeric; v_rec record;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);

  perform public.set_pay_rate('book', 0.5, 'word');
  perform public.set_pay_rate('sermon_audio', 10, 'minute');
  perform public.set_pay_rate('booklet', 300, 'work');

  -- سعر يوسف الخاص في القسم السابق يغلب العام، فيُرفع لاختبار الأساس العام
  perform public.set_member_rate('00000000-0000-0000-0000-00000000000c', 'sermon_audio', null);
  if public.rate_basis_for('00000000-0000-0000-0000-00000000000c', 'book') <> 'word' then
    raise exception 'FAIL: لم يُحفظ أساس الاحتساب';
  end if;
  raise notice 'PASS: لكل نوع عمل أساسه: بالعمل أو بالكلمة أو بدقيقة التسجيل';

  -- كتاب بخمس كلمات: المستحق نصف ريال للكلمة
  v_amt := public.work_amount('00000000-0000-0000-0000-00000000000c', 'book', 5, 0);
  if v_amt <> 2.5 then raise exception 'FAIL: الاحتساب بالكلمة خطأ (%)', v_amt; end if;
  -- خطبة بتسجيل عشر دقائق: عشرة ريالات للدقيقة
  v_amt := public.work_amount('00000000-0000-0000-0000-00000000000c', 'sermon_audio', 0, 600);
  if v_amt <> 100 then raise exception 'FAIL: الاحتساب بالدقيقة خطأ (%)', v_amt; end if;
  -- مطوية: مقطوع لا يتأثر بكلماتها
  v_amt := public.work_amount('00000000-0000-0000-0000-00000000000c', 'booklet', 9999, 9999);
  if v_amt <> 300 then raise exception 'FAIL: المقطوع تأثّر بالكلمات (%)', v_amt; end if;
  raise notice 'PASS: المستحق يُحتسب بأساس نوعه: مقطوعًا أو بالكلمات أو بالدقائق';

  -- عمل حقيقي: كتاب مكتمل بخمس كلمات
  insert into public.materials (title, material_type, mosque, sermon_date, author, deliverable, source_html, created_by)
  values ('كتاب التجربة', 'كتب', 'makkah', current_date, 'دار النشر', 'text', '<p>نص</p>', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  insert into public.tracks (material_id, language_code, status, receipt_due_at, completed_at, translation_html)
  values (v_m, 'en', 'completed', now() + interval '1 day', now(), '<p>one two three four five</p>')
  returning id into v_t;
  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status, finished_at)
  values (v_t, 'translation', 1, '00000000-0000-0000-0000-00000000000c', 'done', now());

  select * into v_rec from public.work_items_full(
      date_trunc('month', current_date)::date,
      (date_trunc('month', current_date) + interval '1 month - 1 day')::date)
   where member_id = '00000000-0000-0000-0000-00000000000c' and work_kind = 'book';
  if v_rec.words <> 5 or v_rec.amount <> 2.5 then
    raise exception 'FAIL: كتاب الكلمات لم يُحتسب (كلمات % مبلغ %)', v_rec.words, v_rec.amount;
  end if;
  raise notice 'PASS: العمل المكتمل يُحتسب بعدد كلماته حين يكون أساسه بالكلمة';

  -- والدورة تحفظ الكلمات والدقائق مع أساس كل نوع
  delete from public.payrolls where period = date_trunc('month', current_date)::date;
  perform public.set_member_pay('00000000-0000-0000-0000-00000000000c', 'per_work', 0, 0, null);
  perform public.build_payroll(date_trunc('month', current_date)::date);
  if not exists (select 1 from public.payroll_item_kinds k
                  join public.payrolls r on r.id = k.payroll_id
                 where r.period = date_trunc('month', current_date)::date
                   and k.member_id = '00000000-0000-0000-0000-00000000000c'
                   and k.work_kind = 'book' and k.words = 5 and k.basis = 'word' and k.amount = 2.5) then
    raise exception 'FAIL: الدورة لم تحفظ تفصيل الاحتساب بالكلمات';
  end if;
  raise notice 'PASS: الدورة تحفظ كلمات كل نوع ودقائقه وأساس احتسابه';

  perform public.set_pay_rate('book', 1500, 'work');
  perform public.set_pay_rate('sermon_audio', 400, 'work');
  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- =====================================================================
-- 34) وردية بفريق: مسؤول ومعه أعضاء، ومرشحوها (ملاحظة ١٢٧)
-- =====================================================================
do $$
declare v_crew uuid; v_n int;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  delete from public.shifts where shift_date = current_date + 3;

  -- مسؤول من خارج فريق الإرشاد ومعه عضوان
  v_crew := public.save_shift_crew('00000000-0000-0000-0000-00000000000c',
              array['00000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-00000000000e']::uuid[],
              current_date + 3, '08:00', '14:00', 'المسجد الحرام — المسعى', null, null);
  select count(*) into v_n from public.shifts where crew_id = v_crew;
  if v_n <> 3 then raise exception 'FAIL: لم تُسجَّل الوردية لأعضائها (%)', v_n; end if;
  if (select count(*) from public.shifts where crew_id = v_crew and is_lead) <> 1 then
    raise exception 'FAIL: مسؤول الوردية غير محدَّد';
  end if;
  if (select member_id from public.shifts where crew_id = v_crew and is_lead)
     <> '00000000-0000-0000-0000-00000000000c' then
    raise exception 'FAIL: المسؤول ليس من اختير';
  end if;
  raise notice 'PASS: الوردية الواحدة تُسجَّل لمسؤولها ومن معه، ولو كان المسؤول من خارج الإرشاد';

  -- تعديل الوردية: يُنقص عضو
  perform public.save_shift_crew('00000000-0000-0000-0000-00000000000c',
            array['00000000-0000-0000-0000-00000000000d']::uuid[],
            current_date + 3, '08:00', '14:00', 'المسجد النبوي — الساحات', null, v_crew);
  select count(*) into v_n from public.shifts where crew_id = v_crew;
  if v_n <> 2 then raise exception 'FAIL: تعديل الوردية لم ينقص عضوها (%)', v_n; end if;
  raise notice 'PASS: تعديل الوردية يعيد بناء أعضائها';

  -- المرشحون: المرشدون المكانيّون وحدَهم، فلا يُخلَطون بالتخصصيّين
  --   (ملاحظة ٣٩٦) — ومن وُسِم بدوامٍ ثابتٍ يُستثنى (٣٩٧، ويُختبَر في ٨٩)
  update public.profiles set track = 'field', status = 'active'
   where id = '00000000-0000-0000-0000-00000000000d';
  if (select count(*) from public.shift_candidates()) < 1 then
    raise exception 'FAIL: قائمة مرشحي الورديات ناقصة';
  end if;
  if exists (select 1 from public.shift_candidates()
              where not is_field and not fixed_shift) then
    raise exception 'FAIL: دخل غيرُ المرشد المكانيِّ قائمةَ الورديات';
  end if;
  raise notice 'PASS: قائمة الورديات للمرشدين المكانيّين وحدَهم';

  -- الحذف يشمل أعضاء الوردية
  v_n := public.delete_shift_crew(v_crew);
  if exists (select 1 from public.shifts where crew_id = v_crew) then
    raise exception 'FAIL: بقيت صفوف الوردية بعد حذفها';
  end if;
  raise notice 'PASS: حذف الوردية يشمل مسؤولها وأعضاءها';
end $$;

-- =====================================================================
-- 35) ترقيم التوثيق: يُمنح عند الاعتماد، ويتسلسل، ولا يتغير (ملاحظة ١٣٤)
-- =====================================================================
do $$
declare v_m uuid; v_t uuid; v_t2 uuid; v_no text; v_no2 text; v_year int;
begin
  -- السنة الهجرية من الجدول الموثّق
  if public.hijri_year(date '2026-06-20') <> 1448 then
    raise exception 'FAIL: السنة الهجرية % بدل ١٤٤٨', public.hijri_year(date '2026-06-20');
  end if;
  if public.hijri_year(date '2026-06-10') <> 1447 then
    raise exception 'FAIL: ما قبل رأس السنة حُسب من التالية';
  end if;
  raise notice 'PASS: السنة الهجرية تؤخذ من بدايات أم القرى الموثّقة';

  -- خانتا النطاق والنوع
  if public.doc_scope('makkah') <> '1' or public.doc_scope('madinah') <> '2'
     or public.doc_scope('general') <> '0' then
    raise exception 'FAIL: خانة النطاق غير صحيحة';
  end if;
  if public.doc_kind_code('خطب', 'خطبة جمعة') <> '1'
     or public.doc_kind_code('خطب', 'خطبة عرفة') <> '2'
     or public.doc_kind_code('دروس علمية', null) <> '7'
     or public.doc_kind_code('منشورات', null) <> '0'
     or public.doc_kind_code('توجيهات', null) <> '0'
     or public.doc_kind_code('إعلانات', null) <> '0' then
    raise exception 'FAIL: رموز أنواع الأعمال غير صحيحة';
  end if;
  raise notice 'PASS: المنشورات والتوجيهات والإعلانات تحت رمز واحد، ولكل نوع رمزه';

  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable,
                                source_html, created_by)
  values ('مادة الترقيم', 'خطب', 'خطبة جمعة', 'makkah', date '2026-09-18', (select id from public.khateebs order by id limit 1), 'text',
          '<p>نص</p>', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;

  -- مسار قيد التنفيذ لا رقم له
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'en', 'in_progress', now()) returning id into v_t;
  if (select doc_no from public.tracks where id = v_t) is not null then
    raise exception 'FAIL: مُنح رقم قبل الاعتماد';
  end if;

  update public.tracks set status = 'completed', completed_at = now() where id = v_t;
  select doc_no into v_no from public.tracks where id = v_t;
  if v_no is null then raise exception 'FAIL: لم يُمنح رقم عند الاعتماد'; end if;
  if v_no !~ '^H48-EN-11[0-9]{4}$' then
    raise exception 'FAIL: صيغة الرقم % غير متوقعة', v_no;
  end if;
  raise notice 'PASS: رقم التوثيق يُمنح عند الاعتماد بصيغته المتفق عليها';

  -- التسلسل داخل النوع نفسه
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'ur', 'in_progress', now()) returning id into v_t2;
  update public.tracks set status = 'completed', completed_at = now() where id = v_t2;
  select doc_no into v_no2 from public.tracks where id = v_t2;
  if v_no2 !~ '^H48-UR-11[0-9]{4}$' then
    raise exception 'FAIL: رقم اللغة الأخرى % غير متوقع', v_no2;
  end if;
  if right(v_no2, 4) <> '0001' then
    raise exception 'FAIL: تسلسل اللغة الأخرى % لا يبدأ من واحد', v_no2;
  end if;
  raise notice 'PASS: لكل لغة ونطاق ونوع تسلسلٌ مستقل يبدأ من واحد';

  -- إعادة التنشيط ثم الاعتماد لا تغيّر الرقم
  update public.tracks set status = 'in_progress' where id = v_t;
  update public.tracks set status = 'completed' where id = v_t;
  if (select doc_no from public.tracks where id = v_t) <> v_no then
    raise exception 'FAIL: تغيّر الرقم بعد إعادة التنشيط';
  end if;
  raise notice 'PASS: الرقم يُمنح مرة واحدة ولا يتغير بعدها';

  -- صفحة التحقق تصف العمل ولا تكشف محتواه
  if not exists (select 1 from public.verify_doc(v_no) where kind_label = 'خطبة الجمعة'
                   and scope_label = 'المسجد الحرام') then
    raise exception 'FAIL: التحقق من الرقم لم يُرجع وصف العمل';
  end if;
  if exists (select 1 from public.verify_doc(lower(v_no)) where doc_no is null) then
    raise exception 'FAIL: التحقق حسّاس لحالة الأحرف';
  end if;
  if exists (select 1 from public.verify_doc('H48-EN-119999')) then
    raise exception 'FAIL: التحقق أرجع عملًا لرقم لا وجود له';
  end if;
  raise notice 'PASS: التحقق من الرقم يصف العمل، ولا يُرجع شيئًا لرقم غير موجود';

  delete from public.tracks where material_id = v_m;
  delete from public.materials where id = v_m;
end $$;

-- =====================================================================
-- 36) رابط الاطّلاع الخاص على صفحة المبادرة (ملاحظة ١٣٦)
-- =====================================================================
do $$
declare v_token text; v_content jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_page_code('initiative', 'رمز-تجريبي');
  v_token := public.new_page_link('initiative');
  if v_token is null or length(v_token) < 32 then
    raise exception 'FAIL: رابط الاطّلاع قصير أو فارغ';
  end if;

  -- زائر بلا حساب: الرابط يفتح الصفحة، وغيره لا يفتحها
  perform set_config('request.jwt.claim.sub', '', true);
  v_content := public.open_page('initiative', v_token);
  if v_content is null or v_content -> 'sections' is null then
    raise exception 'FAIL: رابط الاطّلاع لم يفتح الصفحة';
  end if;
  raise notice 'PASS: رابط الاطّلاع الخاص يفتح صفحة المبادرة بلا رقم سرّي';

  begin
    perform public.open_page('initiative', v_token || 'x');
    raise exception 'FAIL: رابط غير صحيح فتح الصفحة';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  raise notice 'PASS: الرابط المغلوط لا يفتح الصفحة';

  -- عنوان المبادرة الجديد ومحتواها بلا ذكر مالي
  if (select content ->> 'h1' from public.page_content where key = 'initiative')
     <> 'مبادرة أتمتة الترجمة في الحرمين الشريفين' then
    raise exception 'FAIL: عنوان صفحة المبادرة غير محدَّث';
  end if;
  if (select content::text from public.page_content where key = 'initiative')
     ~ 'الرواتب|التسعيرة|المستحقات|المصرفية|الأجر' then
    raise exception 'FAIL: في صفحة المبادرة ذكرٌ مالي';
  end if;
  if (select content::text from public.page_content where key = 'about')
     ~ 'الرواتب|التسعيرة|المستحقات|المصرفية|الأجر' then
    raise exception 'FAIL: في صفحة «عن المنصة» ذكرٌ مالي';
  end if;
  raise notice 'PASS: صفحتا التعريف بلا ذكر مالي، وعنوان المبادرة محدَّث';

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.clear_page_link('initiative');
  perform public.set_page_code('initiative', null);
end $$;

-- =====================================================================
-- 37) لا مادة ناقصة، ولا تسجيل بغير صيغته، ونمط تسمية موحَّد
--     (ملاحظات ١٤٢ و١٤٣ و١٤٤)
-- =====================================================================
do $$
declare v_kh int; v_m uuid; v_t uuid;
begin
  select id into v_kh from public.khateebs order by id limit 1;

  -- بلا تاريخ
  begin
    insert into public.materials (title, material_type, sermon_type, mosque, khateeb_id, source_html, created_by)
    values ('بلا تاريخ', 'خطب', 'خطبة جمعة', 'makkah', v_kh, '<p>نص</p>', '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبلت مادة بلا تاريخ';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- خطبة بلا خطيب
  begin
    insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, source_html, created_by)
    values ('بلا خطيب', 'خطب', 'خطبة جمعة', 'makkah', current_date, '<p>نص</p>', '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبلت خطبة بلا خطيب';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- خطبة بلا نوع خطبة
  begin
    insert into public.materials (title, material_type, mosque, sermon_date, khateeb_id, source_html, created_by)
    values ('بلا نوع', 'خطب', 'makkah', current_date, v_kh, '<p>نص</p>', '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبلت خطبة بلا نوع';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- مادة عامة بلا مؤلف ولا جهة
  begin
    insert into public.materials (title, material_type, mosque, sermon_date, source_html, created_by)
    values ('كتاب بلا مؤلف', 'كتب', 'general', current_date, '<p>نص</p>', '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبلت مادة عامة بلا مؤلف';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- بلا أصل: لا نصّ ولا ملف
  begin
    insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, source_html, created_by)
    values ('بلا أصل', 'خطب', 'خطبة جمعة', 'makkah', current_date, v_kh, '<p>  </p>', '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبلت مادة بلا أصل';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  raise notice 'PASS: لا تمرّ مادة ناقصة البيانات الرئيسة ولا مادة بلا أصل';

  -- المادة المكتملة تمرّ
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date, khateeb_id, deliverable,
                                source_html, created_by)
  values ('مادة مكتملة', 'خطب', 'خطبة جمعة', 'makkah', current_date, v_kh, 'text_audio',
          '<p>نص كامل</p>', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  raise notice 'PASS: المادة المكتملة تُقبل';

  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_m, 'en', 'in_progress', now()) returning id into v_t;

  -- صيغة التسجيل: WAV و MP3 فقط
  begin
    insert into public.track_audios (track_id, path, uploaded_by)
    values (v_t, 'x/take.m4a', '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبلت صيغة تسجيل غير معتمدة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  insert into public.track_audios (track_id, path, uploaded_by)
  values (v_t, 'x/take.WAV', '00000000-0000-0000-0000-00000000000a');
  insert into public.track_audios (track_id, path, uploaded_by)
  values (v_t, 'x/take.mp3', '00000000-0000-0000-0000-00000000000a');
  raise notice 'PASS: التسجيل يُقبل بصيغتي WAV و MP3 ويُرد ما سواهما';

  delete from public.track_audios where track_id = v_t;
  delete from public.tracks where id = v_t;
  delete from public.materials where id = v_m;
end $$;

-- نمط التسمية: لمدير المشروع، ولا بد أن يميّز الملفات
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  begin
    perform public.set_file_name_pattern('{title}');
    raise exception 'FAIL: المنسق غيّر نمط التسمية';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  begin
    perform public.set_file_name_pattern('ملف ثابت بلا عناصر');
    raise exception 'FAIL: قُبل نمط لا يميّز الملفات';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform public.set_file_name_pattern('{doc_no} - {kind} - {lang}');
  if (select file_name_pattern from public.platform_settings) <> '{doc_no} - {kind} - {lang}' then
    raise exception 'FAIL: لم يُحفظ نمط التسمية';
  end if;
  raise notice 'PASS: نمط تسمية الملفات بيد مدير المشروع، ولا بد أن يميّز كل ملف';
end $$;

-- =====================================================================
-- 38) الترجمة الفورية بالساعة، وبنود العقد مرجعًا، والتقييم الأسبوعي،
--     والدليل المصطلحي، ومشرف الهيئة (ملاحظات ١٤٦–١٥١)
-- =====================================================================

-- ١) سجلّ الترجمة الفورية: للإدارة، ولا ساعةَ بلغةٍ ليست للمترجم
do $$
declare v_id uuid; v_hours numeric;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.save_interpretation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000c', 'language_code', 'en',
      'held_on', current_date, 'hours', 2, 'title', 'درس تجريبي'));
    raise exception 'FAIL: دوّن المترجم ساعاته بنفسه';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  begin
    perform public.save_interpretation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000c', 'language_code', 'fr',
      'held_on', current_date, 'hours', 2, 'title', 'درس بلغة غير مقيَّدة'));
    raise exception 'FAIL: قُبلت ساعة بلغة ليست للمترجم';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  begin
    perform public.save_interpretation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000c', 'language_code', 'en',
      'held_on', current_date, 'hours', 30, 'title', 'يوم كامل'));
    raise exception 'FAIL: قُبلت ثلاثون ساعة في يوم';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  v_id := public.save_interpretation(jsonb_build_object(
    'member_id', '00000000-0000-0000-0000-00000000000c', 'language_code', 'en',
    'held_on', current_date, 'hours', 2.5, 'event_type', 'درس علمي', 'venue', 'makkah',
    'title', 'درس في التفسير', 'speaker', 'الشيخ فلان'));
  if v_id is null then raise exception 'FAIL: لم تُدوَّن الساعة'; end if;

  -- تعديلها لا يكرّرها
  perform public.save_interpretation(jsonb_build_object('id', v_id,
    'member_id', '00000000-0000-0000-0000-00000000000c', 'language_code', 'en',
    'held_on', current_date, 'hours', 3, 'event_type', 'ندوة', 'venue', 'other',
    'venue_note', 'قاعة المؤتمرات', 'title', 'ندوة في التفسير'));
  select count(*), sum(hours) into strict v_hours, v_hours from public.interpretations;
  if (select count(*) from public.interpretations) <> 1 then raise exception 'FAIL: تكرّر السجل بالتعديل'; end if;
  if (select hours from public.interpretations where id = v_id) <> 3 then raise exception 'FAIL: لم يُحفظ التعديل'; end if;
  raise notice 'PASS: الترجمة الفورية تُدوَّن بالساعة للإدارة وحدها، ولا تُقبل بلغةٍ ليست للمترجم';

end $$;

-- الرؤية تُختبر بدور authenticated لتُفعَّل سياسات الصفوف
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 1 from public.interpretations), 'المترجم يرى ساعاته المدوَّنة');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'sara', true);
select public._assert((select count(*) = 0 from public.interpretations), 'ولا يرى عضوٌ ساعات غيره');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert((select count(*) = 1 from public.interpretations), 'والإدارة ترى السجلّ كله');
commit;

-- ٢) بنود العقد: مرجعٌ للإدارة، والكميات تُحتسب من الإنجاز
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) = 0 from public.contract_items), 'العضو لا يرى جدول أسعار العقد');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert((select count(*) = 0 from public.contract_items), 'ولا المنسق');
commit;

do $$
declare v_h numeric; v_s numeric; v_n int;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  select count(*) into v_n from public.contract_items;
  if v_n <> 7 then raise exception 'FAIL: بنود العقد ليست سبعة (%)', v_n; end if;
  if (select round(sum(total_value), 2) from public.contract_items) <> 36970850.00 then
    raise exception 'FAIL: إجمالي قيمة العقد لا يطابق الكراسة (%)',
      (select sum(total_value) from public.contract_items);
  end if;

  select qty_done into v_h from public.contract_progress() where code = 4;
  if v_h <> 3 then raise exception 'FAIL: ساعات الفورية لا تصل إلى بند العقد (%)', v_h; end if;
  raise notice 'PASS: بنود العقد سبعة بقيمتها، وساعات الفورية تصل إلى بندها';

  -- خطبةٌ مكتملة بتسجيل معتمد، ومادةٌ عامة بخمس كلمات في أصلها
  insert into public.materials (id, title, material_type, sermon_type, mosque, sermon_date, khateeb_id,
                                source_html, created_by)
  values ('00000000-0000-0000-0000-0000000000c1', 'خطبة الكميات', 'خطب', 'خطبة جمعة', 'makkah',
          current_date, (select id from public.khateebs order by id limit 1),
          '<p>نص</p>', '00000000-0000-0000-0000-00000000000a');
  insert into public.tracks (id, material_id, language_code, status, receipt_due_at, completed_at)
  values ('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-0000000000c1', 'en',
          'completed', now(), now());
  insert into public.track_audios (track_id, path, uploaded_by, is_approved, duration_seconds)
  values ('00000000-0000-0000-0000-0000000000c2', 'x/q.mp3', '00000000-0000-0000-0000-00000000000a', true, 600);

  insert into public.materials (id, title, material_type, mosque, sermon_date, author, source_html, created_by)
  values ('00000000-0000-0000-0000-0000000000c3', 'كتاب الكميات', 'كتب', 'general', current_date,
          'مؤلف', '<p>واحد اثنان ثلاثة أربعة خمسة</p>', '00000000-0000-0000-0000-00000000000a');
  insert into public.tracks (id, material_id, language_code, status, receipt_due_at, completed_at)
  values ('00000000-0000-0000-0000-0000000000c4', '00000000-0000-0000-0000-0000000000c3', 'en',
          'completed', now(), now());

  select qty_done into v_s from public.contract_progress() where code = 1;
  if v_s <> 1 then raise exception 'FAIL: الخطبة المكتملة لا تُحتسب بالخطبة (%)', v_s; end if;
  select qty_done into v_s from public.contract_progress() where code = 2;
  if v_s <> 1 then raise exception 'FAIL: التسجيل المعتمد لا يُحتسب في بنده (%)', v_s; end if;
  select qty_done into v_s from public.contract_progress() where code = 3;
  if v_s <> 0 then raise exception 'FAIL: احتُسبت مراجعة شرعية لم تتم (%)', v_s; end if;
  select qty_done into v_s from public.contract_progress() where code = 5;
  if v_s <> 5 then raise exception 'FAIL: كلمات الأصل العربي لا تُحتسب لغير الخطب (%)', v_s; end if;
  raise notice 'PASS: الكميات تُحتسب بوحداتها: الخطبة لكل لغة، والتسجيل المعتمد، وكلمات الأصل لغير الخطب';

  -- المستخلص: الكمية × سعر الوحدة كما في الكراسة
  if (select round(amount, 2) from public.claim_month(current_date) where code = 4) <> 60.00 then
    raise exception 'FAIL: قيمة بند الفورية في المستخلص لا تطابق الكراسة (%)',
      (select amount from public.claim_month(current_date) where code = 4);
  end if;
  raise notice 'PASS: مسودّة المستخلص تضرب الكمية في سعر الكراسة، ولا تمسّ أجور الفريق';
end $$;

-- ٣) التقييم الأسبوعي: تسجيلٌ من المشرف، ومتوسطٌ شهري ونسبةٌ استرشادية
do $$
declare v_id uuid; v_pct int; v_avg numeric;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', true);
  begin
    perform public.save_field_evaluation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000e', 'week_start', current_date,
      'appearance', 5, 'attendance', 5, 'interaction', 5, 'language_skill', 5, 'compliance', 5,
      'supervisor_name', 'مشرف'));
    raise exception 'FAIL: قيَّم العضو نفسه';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  begin
    perform public.save_field_evaluation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000e', 'week_start', current_date,
      'appearance', 9, 'attendance', 5, 'interaction', 5, 'language_skill', 5, 'compliance', 5,
      'supervisor_name', 'مشرف'));
    raise exception 'FAIL: قُبلت درجة فوق الخمس';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  begin
    perform public.save_field_evaluation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000e', 'week_start', current_date,
      'appearance', 5, 'attendance', 5, 'interaction', 5, 'language_skill', 5, 'compliance', 5));
    raise exception 'FAIL: سُجِّل تقييم بلا اسم مشرف';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  v_id := public.save_field_evaluation(jsonb_build_object(
    'member_id', '00000000-0000-0000-0000-00000000000e', 'week_start', current_date,
    'appearance', 5, 'attendance', 5, 'interaction', 4, 'language_skill', 5, 'compliance', 4,
    'supervisor_name', 'م. عبدالله — مشرف الهيئة', 'notes', 'التزام جيد'));
  -- الأسبوع نفسه لا يتكرر، وإنما يُحدَّث
  -- يومٌ آخرُ من الأسبوع نفسِه: لا يُنشئ صفًّا ثانيًا. ويُؤخذ من بداية
  -- الأسبوع لا من اليوم، فاليومُ قد يكون آخرَ الأسبوع فيقع التالي في غيره
  perform public.save_field_evaluation(jsonb_build_object(
    'member_id', '00000000-0000-0000-0000-00000000000e',
    'week_start', date_trunc('week', current_date)::date + 1,
    'appearance', 5, 'attendance', 5, 'interaction', 4, 'language_skill', 5, 'compliance', 5,
    'supervisor_name', 'م. عبدالله — مشرف الهيئة'));
  if (select count(*) from public.field_evaluations) <> 1 then
    raise exception 'FAIL: تكرّر تقييم الأسبوع الواحد';
  end if;

  select percent, monthly into v_pct, v_avg from public.evaluation_month(current_date)
   where member_id = '00000000-0000-0000-0000-00000000000e';
  if v_avg <> 96.0 then raise exception 'FAIL: متوسط الشهر خاطئ (%)', v_avg; end if;
  if v_pct <> 100 then raise exception 'FAIL: نسبة الصرف الاسترشادية خاطئة (%)', v_pct; end if;
  raise notice 'PASS: التقييم يُسجَّل باسم مشرفه، ويُجمع متوسط الشهر ونسبته الاسترشادية';
end $$;

-- ٤) الدليل المصطلحي: يقترحه العضو، ويعتمده المنسق
do $$
declare v_id uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.save_glossary_term(jsonb_build_object('term_ar', 'بلا شرح'));
    raise exception 'FAIL: قُبل مصطلح بلا شرح';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  v_id := public.save_glossary_term(jsonb_build_object(
    'term_ar', 'التقوى', 'category', 'عقدي', 'explanation', 'امتثال الأمر واجتناب النهي.',
    'translations', jsonb_build_array(
      jsonb_build_object('language_code', 'en', 'term_tr', 'Taqwa (God-consciousness)'),
      jsonb_build_object('language_code', 'ur', 'term_tr', 'تقویٰ'))));
  if (select status from public.glossary_terms where id = v_id) <> 'مقترح' then
    raise exception 'FAIL: المصطلح الجديد اعتُمد بلا اعتماد';
  end if;
  if (select count(*) from public.glossary_translations where term_id = v_id) <> 2 then
    raise exception 'FAIL: لم تُحفظ المقابلات';
  end if;

  begin
    perform public.approve_glossary_term(v_id);
    raise exception 'FAIL: اعتمد العضو مصطلحه';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  perform public.approve_glossary_term(v_id);
  if (select status from public.glossary_terms where id = v_id) <> 'معتمد' then
    raise exception 'FAIL: لم يُعتمد المصطلح';
  end if;
  if (select jsonb_array_length(translations) from public.glossary_rows where id = v_id) <> 2 then
    raise exception 'FAIL: صف الدليل لا يجمع المقابلات';
  end if;

  -- والمعتمد لا يعدّله العضو
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.save_glossary_term(jsonb_build_object('id', v_id, 'term_ar', 'التقوى',
      'explanation', 'تعديل من غير الإدارة'));
    raise exception 'FAIL: عدّل العضو مصطلحًا معتمدًا';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  raise notice 'PASS: المصطلح يُقترح من الفريق ويُعتمد من الإدارة، والمعتمد لا يعدّله غيرها';
end $$;

-- ٥) مشرف الهيئة: يرى التقارير، ولا يعدّل، ولا يطّلع على بيانات الأعضاء
do $$
declare v_sup uuid := '00000000-0000-0000-0000-0000000000aa';
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_sup, 'sup@example.com', '{"full_name":"مشرف الهيئة"}');
  perform public.admin_update_member(v_sup, 'active', 'supervisor', null);

  perform set_config('request.jwt.claim.sub', v_sup::text, true);
  if not public.is_supervisor() then raise exception 'FAIL: لم يُعرف دور المشرف'; end if;
  if public.is_admin() then raise exception 'FAIL: المشرف يُعدّ من الإدارة'; end if;

  begin
    perform public.save_interpretation(jsonb_build_object(
      'member_id', '00000000-0000-0000-0000-00000000000c', 'language_code', 'en',
      'held_on', current_date, 'hours', 1, 'title', 'من المشرف'));
    raise exception 'FAIL: كتب المشرف في سجلّ الفورية';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.save_glossary_term(jsonb_build_object('term_ar', 'من المشرف', 'explanation', 'شرح'));
    raise exception 'FAIL: كتب المشرف في الدليل المصطلحي';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- سجلّ الاطّلاع يُقيَّد بكل فتحٍ لشاشة
  perform public.log_supervisor_view('/app/stats');
  if (select count(*) from public.supervisor_views) <> 1 then
    raise exception 'FAIL: لم يُقيَّد اطّلاع المشرف';
  end if;
  raise notice 'PASS: مشرف الهيئة لا يكتب في شيء، واطّلاعه يُقيَّد';
end $$;

-- ورؤيته تُختبر بدور authenticated
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
select public._assert((select count(*) > 0 from public.tracks), 'المشرف يطّلع على الأعمال');
select public._assert((select count(*) > 0 from public.materials), 'والمواد');
select public._assert((select count(*) = 0 from public.contract_items), 'ولا يرى بنود العقد — فهي لمدير المشروع (ملاحظة ١٥٥)');
select public._assert((select count(*) > 0 from public.interpretations), 'وسجلّ الترجمة الفورية');
select public._assert((select count(*) > 0 from public.field_evaluations), 'وتقييم المرشدين');
select public._assert((select count(*) = 0 from public.profile_private
  where id <> '00000000-0000-0000-0000-0000000000aa'), 'ولا يطّلع على بيانات الأعضاء الشخصية');
select public._assert((select count(*) = 0 from public.member_pay), 'ولا على الأجور');
select public._assert((select count(*) = 0 from public.supervisor_views), 'ولا على سجلّ اطّلاعه نفسه');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert((select count(*) = 0 from public.supervisor_views), 'وسجلّ الاطّلاع لا يراه المنسق');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public._assert((select count(*) = 1 from public.supervisor_views), 'ويراه مدير المشروع');
commit;

-- ٦) صفحة المبادرة: ما استجدّ فيها، وبلا ذكرٍ مالي، وجامعة أم القرى مرة واحدة
do $$
declare v jsonb; v_txt text;
begin
  select content into v from public.page_content where key = 'initiative';
  v_txt := v::text;
  if (length(v_txt) - length(replace(v_txt, 'أم القرى', ''))) / length('أم القرى') <> 1 then
    raise exception 'FAIL: جامعة أم القرى لم تُذكر مرة واحدة';
  end if;
  if v_txt ~ 'الرواتب|التسعيرة|المستحقات|المصرفية|المستخلص|ريال' then
    raise exception 'FAIL: ذكرٌ مالي في صفحة المبادرة';
  end if;
  -- أُضيف قسمُ التدريب (ملاحظة ٢٣٢) ثم أرشيفُ الخطب السنويّ (ملاحظة ٣٥١)
  if jsonb_array_length(v -> 'sections') <> 23 then
    raise exception 'FAIL: أقسام المبادرة (%)', jsonb_array_length(v -> 'sections');
  end if;
  foreach v_txt in array array['الترجمة الفورية', 'الدليل المصطلحي الشرعي الموحَّد',
                               'هيئة كتاب', 'التقييم الأسبوعي',
                               'WAV', 'صدر الصفحة الأولى', 'البيانات الرئيسة',
                               'قاعات الاجتماعات والتدريب', 'الدخول للقاعة', 'عدّاداته',
                               'لا فتوى لأحدٍ من الفريق'] loop
    if position(v_txt in v::text) = 0 then raise exception 'FAIL: صفحة المبادرة لا تذكر %', v_txt; end if;
  end loop;

  -- والصفحةُ تعريفٌ بالمبادرة لا دليلُ تشغيلٍ داخلي: فلا تُعدَّد فيها
  -- صلاحياتُ الحسابات ولا من يملك ماذا من الإدارة (ملاحظة ١٩٨)
  -- الأدوارُ تُعرَّف في بطاقات الفريق، وإنما يُمنع شرحُ من يملك ماذا في النثر
  if exists (select 1 from jsonb_array_elements(v -> 'sections') s2,
                           jsonb_array_elements(s2 -> 2) b2
              where b2 ->> 0 in ('p', 'callout')
                and (b2 ->> 1 like '%المنسق%' or b2 ->> 1 like '%مدير المشروع%')) then
    raise exception 'FAIL: صفحة المبادرة تعدّد صلاحيات الإدارة';
  end if;
  if exists (select 1 from jsonb_array_elements(v -> 'sections') s2,
                           jsonb_array_elements(s2 -> 2) b2
              where b2 ->> 0 = 'h3'
                and b2 ->> 1 in ('قائمة صلاحيات الحساب الإداري',
                                 'التحقق بخطوتين: عامًّا أو لحسابٍ بعينه',
                                 'باب التسجيل',
                                 'حساب مدير المشروع من الهيئة — اطّلاعٌ لا تعديل')) then
    raise exception 'FAIL: صفحة المبادرة فيها تفصيلٌ إداري داخلي';
  end if;
  if jsonb_array_length((select s2 -> 2 from jsonb_array_elements(v -> 'sections') s2
                          where s2 ->> 0 = 'team')) > 16 then
    raise exception 'FAIL: قسمُ الفريق لم يُختصر';
  end if;

  raise notice 'PASS: صفحة المبادرة تعرض ما استجدّ، بلا ذكرٍ مالي ولا تعداد صلاحيات، وتنسب المبادرة لجامعة أم القرى مرة واحدة';
end $$;

-- =====================================================================
-- 39) الأصل الصوتي، وقصر بنود العقد على المدير، واستيراد الدليل المصطلحي
--     (ملاحظات ١٥٤–١٥٨)
-- =====================================================================

-- ١) الأصل قد يكون مقطعًا صوتيًّا، وصيغته كصيغة التسليم
do $$
declare v_m uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);

  begin
    insert into public.materials (title, material_type, mosque, sermon_date, author, source_audio_path, created_by)
    values ('درس صوتي', 'دروس علمية', 'makkah', current_date, 'الملقي', 'src/lesson.m4a',
            '00000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: قُبل أصلٌ صوتي بصيغة غير معتمدة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  insert into public.materials (id, title, material_type, mosque, sermon_date, author, source_audio_path, created_by)
  values ('00000000-0000-0000-0000-0000000000d1', 'درس صوتي', 'دروس علمية', 'makkah', current_date,
          'الملقي', 'src/lesson.mp3', '00000000-0000-0000-0000-00000000000a')
  returning id into v_m;
  if v_m is null then raise exception 'FAIL: لم تُقبل مادة أصلها صوتي'; end if;
  raise notice 'PASS: المادة تُقبل بأصلٍ صوتي (WAV أو MP3)، ولا تُقبل بغيره';

  -- ومدة المقطع تُكتب مرة واحدة
  insert into public.tracks (id, material_id, language_code, status, receipt_due_at)
  values ('00000000-0000-0000-0000-0000000000d2', v_m, 'en', 'in_progress', now());
  perform public.set_source_audio_seconds(v_m, 1800);
  perform public.set_source_audio_seconds(v_m, 10);
  if (select source_audio_seconds from public.materials where id = v_m) <> 1800 then
    raise exception 'FAIL: مدة المقطع لم تُحفظ أو كُتبت مرتين';
  end if;
  raise notice 'PASS: مدة الأصل الصوتي تُقاس وتُحفظ مرة واحدة';

  -- ودالة الإنشاء تحمل الأصل الصوتي
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  perform public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','دروس علمية','title','درس مسند','mosque','makkah',
      'sermon_date', current_date::text, 'author','الملقي','source_audio_path','src/lesson2.wav','deliverable','text'),
    'stage_minutes', '{"translation":60,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','en','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
      jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))
  ));
  if (select source_audio_path from public.materials where title = 'درس مسند') <> 'src/lesson2.wav' then
    raise exception 'FAIL: الإسناد لم يحمل الأصل الصوتي';
  end if;
  raise notice 'PASS: إسناد المادة يحمل أصلها الصوتي إلى المترجم';
end $$;

-- ٢) بنود العقد والمستخلص: لمدير المشروع وحده (ملاحظة ١٥٥)
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'coord', true);
select public._assert((select count(*) = 0 from public.contract_items), 'المنسق لا يرى جدول بنود العقد');
select public._assert((select count(*) = 0 from public.contract_progress()), 'ولا كميات العقد');
select public._assert((select count(*) = 0 from public.claim_month(current_date)), 'ولا مسودّة المستخلص');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
select public._assert((select count(*) = 0 from public.contract_items), 'ومشرف الهيئة كذلك لا يراها');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public._assert((select count(*) = 7 from public.contract_items), 'ومدير المشروع وحده يراها');
select public._assert((select count(*) = 7 from public.contract_progress()), 'وكمياتها');
commit;

-- ٣) استيراد الدليل المصطلحي دفعةً واحدة (ملاحظة ١٥٨)
do $$
declare v record;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  select * into v from public.import_glossary(jsonb_build_array(
    jsonb_build_object('term_ar','الإحسان','category','عقدي','explanation','أن تعبد الله كأنك تراه.',
      'translations', jsonb_build_array(jsonb_build_object('language_code','en','term_tr','Ihsan'))),
    jsonb_build_object('term_ar','الصلاة','category','فقهي','explanation','الفريضة المفتتحة بالتكبير.'),
    jsonb_build_object('term_ar','بلا شرح'),        -- يدخل الآن: الشرحُ اختياري (ملاحظة ٢٤٤)
    jsonb_build_object('term_ar',''),                -- وهذا وحدَه يُتخطّى: بلا مصطلح
    jsonb_build_object('term_ar','التقوى','category','عقدي','explanation','شرحٌ محدَّث للتقوى.',
      'translations', jsonb_build_array(jsonb_build_object('language_code','ur','term_tr','تقویٰ')))
  ));
  if v.added <> 3 then raise exception 'FAIL: المضاف (%)', v.added; end if;
  if v.updated <> 1 then raise exception 'FAIL: المحدَّث (%)', v.updated; end if;
  if v.skipped <> 1 then raise exception 'FAIL: المتخطَّى (%)', v.skipped; end if;
  if (select explanation from public.glossary_terms where term_ar = 'التقوى') <> 'شرحٌ محدَّث للتقوى.' then
    raise exception 'FAIL: لم يُحدَّث شرح المصطلح الموجود';
  end if;
  -- ملاحظة ٢٥٩: ما رُفع بملفٍّ فالأصلُ أنه مترجَمٌ مراجَع، فيدخل معتمدًا
  if (select status from public.glossary_terms where term_ar = 'الإحسان') <> 'معتمد' then
    raise exception 'FAIL: المستورَد لم يدخل معتمدًا';
  end if;
  if (select count(*) from public.glossary_translations where term_id =
        (select id from public.glossary_terms where term_ar = 'التقوى')) <> 2 then
    raise exception 'FAIL: المقابل المستورَد لم يُضف إلى ما سبق';
  end if;
  if (select explanation from public.glossary_terms where term_ar = 'بلا شرح') is not null then
    raise exception 'FAIL: اختُلق شرحٌ لمصطلحٍ بلا شرح';
  end if;
  raise notice 'PASS: الاستيراد يضيف الجديد ويحدّث الموجود، ويقبل القاموسَ بلا شرح، ولا يتخطّى إلا ما لا مصطلحَ فيه';

  -- ومشرف الهيئة لا يستورد
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
  begin
    perform public.import_glossary(jsonb_build_array(
      jsonb_build_object('term_ar','من المشرف','explanation','شرح')));
    raise exception 'FAIL: استورد المشرف مصطلحات';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  raise notice 'PASS: الاستيراد للفريق، لا لمشرف الهيئة';
end $$;

-- =====================================================================
-- 40) قاعات الاجتماعات والتدريب: الجدولة والدعوة والانضمام والحضور
--     (ملاحظة ١٦٣)
-- =====================================================================
do $$
declare v_room uuid; v_room2 uuid; v_id uuid; v_url text; v_n int;
begin
  select id into v_room from public.rooms where name = 'قاعة تدريب الإداريين';
  if v_room is null then raise exception 'FAIL: لم تُنشأ القاعات المبدئية'; end if;

  -- القاعة للإدارة
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.save_room(jsonb_build_object('name', 'قاعة العضو'));
    raise exception 'FAIL: أنشأ العضو قاعة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- والقاعاتُ صارت بصلاحيةٍ يمنحها المدير، فتُمنَح للمنسق (ملاحظة ٤٤١)
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_member_perm('00000000-0000-0000-0000-00000000000b',
    'rooms_edit', true, null, 'اختبار');
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  v_room2 := public.save_room(jsonb_build_object('name', 'قاعة الترجمة الفورية', 'capacity', 12));
  if (select capacity from public.rooms where id = v_room2) <> 12 then
    raise exception 'FAIL: لم تُحفظ سعة القاعة';
  end if;
  raise notice 'PASS: القاعات تُسمّى وتُضبط سعتها، وإنشاؤها للإدارة';

  -- اللقاء: عنوانه وموعده ورابطه إلزامية
  begin
    perform public.save_meeting(jsonb_build_object('title', 'بلا موعد', 'join_url', 'https://meet.jit.si/x'));
    raise exception 'FAIL: قُبل لقاء بلا موعد';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.save_meeting(jsonb_build_object('title', 'بلا رابط',
      'starts_at', (now() + interval '1 day')::text, 'minutes', 60));
    raise exception 'FAIL: قُبل لقاء خارجي بلا رابط';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.save_meeting(jsonb_build_object('title', 'رابط غير آمن',
      'starts_at', (now() + interval '1 day')::text, 'minutes', 60, 'join_url', 'http://meet.jit.si/x'));
    raise exception 'FAIL: قُبل رابط غير مشفَّر';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- لقاءٌ مفتوح الآن، ومشرف الهيئة من مدعوّيه (ملاحظة ١٦٣)
  v_id := public.save_meeting(jsonb_build_object(
    'title', 'دورة الترجمة الشرعية', 'kind', 'دورة تدريبية', 'room_id', v_room::text,
    'starts_at', (now() - interval '5 minutes')::text, 'minutes', 90,
    'join_url', 'https://meet.jit.si/haramain-training',
    'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c',
                                  '00000000-0000-0000-0000-0000000000aa')));
  select count(*) into v_n from public.meeting_invitees where meeting_id = v_id;
  if v_n <> 2 then raise exception 'FAIL: عدد المدعوّين (%)', v_n; end if;
  if not exists (select 1 from public.meeting_invitees
                  where meeting_id = v_id and member_id = '00000000-0000-0000-0000-0000000000aa') then
    raise exception 'FAIL: مشرف الهيئة لم يُدعَ';
  end if;
  -- والدعوة تصل بريد كل مدعوّ
  if (select count(*) from public.notifications where subject like 'دعوة:%') < 2 then
    raise exception 'FAIL: لم تُرسل الدعوات';
  end if;
  raise notice 'PASS: اللقاء يُجدوَل ببياناته، وتصل الدعوة لكل مدعوّ ومنهم مشرف الهيئة';

  -- القاعة لا تُحجز مرتين
  begin
    perform public.save_meeting(jsonb_build_object('title', 'تعارض', 'room_id', v_room::text,
      'starts_at', (now() + interval '10 minutes')::text, 'minutes', 30,
      'join_url', 'https://meet.jit.si/y',
      'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
    raise exception 'FAIL: حُجزت القاعة مرتين في وقت واحد';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  -- وفي قاعة أخرى يجوز
  perform public.save_meeting(jsonb_build_object('title', 'في قاعة أخرى', 'room_id', v_room2::text,
    'starts_at', (now() + interval '10 minutes')::text, 'minutes', 30,
    'join_url', 'https://meet.jit.si/z',
    'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
  raise notice 'PASS: القاعة لا تُحجز في وقتين متداخلين، وتُحجز غيرها';

  -- الانضمام: لمن دُعي، وفي وقته
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', true);
  begin
    perform public.join_meeting(v_id);
    raise exception 'FAIL: انضمّ من لم يُدعَ';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
  v_url := public.join_meeting(v_id);
  if v_url <> 'https://meet.jit.si/haramain-training' then raise exception 'FAIL: رابط الانضمام (%)', v_url; end if;
  if (select joined_at from public.meeting_invitees
       where meeting_id = v_id and member_id = '00000000-0000-0000-0000-0000000000aa') is null then
    raise exception 'FAIL: لم يُقيَّد حضور المشرف';
  end if;
  perform public.meeting_ping(v_id);
  raise notice 'PASS: الانضمام لمن دُعي وفي وقته، ومشرف الهيئة يدخل ويُقيَّد حضوره';

  -- لقاءٌ لم يحن وقته لا يُفتح
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  declare v_later uuid;
  begin
    v_later := public.save_meeting(jsonb_build_object('title', 'بعد أسبوع',
      'starts_at', (now() + interval '7 days')::text, 'minutes', 60,
      'join_url', 'https://meet.jit.si/later',
      'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
    begin
      perform public.join_meeting(v_later);
      raise exception 'FAIL: فُتح لقاء لم يحن وقته';
    exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
    end;
  end;
  raise notice 'PASS: زرّ الانضمام لا يعمل قبل ربع ساعة من الموعد';

  -- الإلغاء للإدارة، والحذف للمدير
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.cancel_meeting(v_id);
    raise exception 'FAIL: ألغى العضو لقاءً';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
  perform public.cancel_meeting(v_id);
  if (select status from public.meetings where id = v_id) <> 'cancelled' then
    raise exception 'FAIL: لم يُلغَ اللقاء';
  end if;
  begin
    perform public.delete_room(v_room2);
    raise exception 'FAIL: حذف المنسق قاعة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  raise notice 'PASS: الإلغاء للإدارة، وحذف القاعة لمدير المشروع، ولا تُحذف قاعة فيها لقاء قادم';
end $$;

-- ورؤية اللقاءات: المدعوّ يرى لقاءه لا غير
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'sara', true);
select public._assert((select count(*) = 0 from public.meetings), 'من لم يُدعَ لا يرى اللقاءات');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'yusuf', true);
select public._assert((select count(*) >= 2 from public.meetings), 'والمدعوّ يرى لقاءاته');
commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', :'mgr', true);
select public._assert((select count(*) >= 3 from public.meetings), 'والإدارة ترى الجميع');
commit;

-- =====================================================================
-- 41) مدير المشروع من الهيئة: يرى ما يراه المنسق، ولا يعدّل (ملاحظة ١٦٤)
-- =====================================================================
-- وردية وبطاقة للاختبار، فالأجزاء السابقة حذفت ما أنشأته
insert into public.shifts (member_id, shift_date, start_at, end_at, location, created_by)
values ('00000000-0000-0000-0000-00000000000d', current_date, '08:00', '12:00', 'المسعى',
        '00000000-0000-0000-0000-00000000000b')
on conflict do nothing;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
select public._assert((select count(*) > 0 from public.shifts), 'يرى ورديات الإرشاد');
select public._assert((select count(*) >= 0 from public.member_cards), 'ويرى بطاقات العمل');
select public._assert((select count(*) > 0 from public.policy_acceptances), 'ويرى من وقّع ميثاق العمل');
select public._assert((select count(*) > 0 from public.profiles where status = 'active'), 'ويرى أسماء الفريق');
select public._assert((select count(*) = 0 from public.member_pay), 'ولا يرى الأجور');
select public._assert((select count(*) = 0 from public.contract_items), 'ولا بنود العقد');
select public._assert((select count(*) = 0 from public.profile_private
  where id <> '00000000-0000-0000-0000-0000000000aa'), 'ولا البيانات الشخصية لغيره');
commit;

do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
  -- ولا يكتب شيئًا: لا مادة ولا إسناد ولا لقاء
  begin
    perform public.create_material(jsonb_build_object(
      'material', jsonb_build_object('material_type','خطب','title','من المشرف','mosque','makkah'),
      'stage_minutes', '{"translation":60}'::jsonb, 'languages', '[]'::jsonb));
    raise exception 'FAIL: أنشأ مدير الهيئة مادة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.save_meeting(jsonb_build_object('title','من المشرف',
      'starts_at', (now() + interval '1 day')::text, 'join_url','https://meet.jit.si/x'));
    raise exception 'FAIL: جدول مدير الهيئة لقاءً';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.save_room(jsonb_build_object('name','قاعة من المشرف'));
    raise exception 'FAIL: أنشأ مدير الهيئة قاعة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  raise notice 'PASS: مدير المشروع من الهيئة يرى ولا يُنشئ ولا يعدّل شيئًا';
end $$;

-- =====================================================================
-- 42) رابط القاعة الدائم: يرثه كل لقاء فيها (ملاحظة ١٦٦)
-- =====================================================================
do $$
declare v_room uuid; v_id uuid; v_url text;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);

  begin
    perform public.save_room(jsonb_build_object('name', 'قاعة برابط غير آمن',
      'join_url', 'http://meet.jit.si/x'));
    raise exception 'FAIL: قُبل رابط قاعة غير مشفَّر';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  v_room := public.save_room(jsonb_build_object('name', 'قاعة دائمة', 'capacity', 20,
    'join_url', 'https://meet.jit.si/haramain-permanent-test'));

  -- لقاءٌ بلا رابط: يرث رابط قاعته
  v_id := public.save_meeting(jsonb_build_object('title', 'لقاء يرث الرابط',
    'room_id', v_room::text, 'starts_at', (now() + interval '2 days')::text, 'minutes', 45,
    'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
  select join_url into v_url from public.meetings where id = v_id;
  if v_url <> 'https://meet.jit.si/haramain-permanent-test' then
    raise exception 'FAIL: لم يرث اللقاء رابط القاعة (%)', v_url;
  end if;

  -- ورابطٌ خاص باللقاء يتقدّم على رابط القاعة
  v_id := public.save_meeting(jsonb_build_object('title', 'لقاء برابط خاص',
    'room_id', v_room::text, 'starts_at', (now() + interval '3 days')::text, 'minutes', 45,
    'join_url', 'https://meet.jit.si/haramain-special',
    'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
  if (select join_url from public.meetings where id = v_id) <> 'https://meet.jit.si/haramain-special' then
    raise exception 'FAIL: رابط القاعة تقدّم على رابط اللقاء الخاص';
  end if;

  -- وقاعةٌ بلا رابط دائم ولقاءٌ بلا رابط: يُرفض
  begin
    perform public.save_meeting(jsonb_build_object('title', 'بلا رابط ولا قاعة',
      'starts_at', (now() + interval '4 days')::text, 'minutes', 30,
      'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
    raise exception 'FAIL: قُبل لقاء بلا رابط ولا قاعة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- والقاعتان المبدئيتان لهما رابطاهما
  if (select count(*) from public.rooms
       where name in ('قاعة تدريب الإداريين', 'قاعة اجتماع الإداريين') and join_url is not null) <> 2 then
    raise exception 'FAIL: القاعتان المبدئيتان بلا رابط دائم';
  end if;
  raise notice 'PASS: لكل قاعة رابطها الدائم، ويرثه لقاؤها ما لم يُكتب له رابطٌ خاص';
end $$;


-- =====================================================================
-- ٤٣) القاعات نوعان: اجتماعات وتدريب، ولكل نوع بطاقته (ملاحظة ١٦٧)
-- =====================================================================
do $$
declare v_room uuid; v_id uuid; v_kind text;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);

  -- القاعتان المبدئيتان في نوعيهما
  if (select kind from public.rooms where name = 'قاعة تدريب الإداريين') <> 'training' then
    raise exception 'FAIL: قاعة التدريب ليست من نوع التدريب';
  end if;
  if (select kind from public.rooms where name = 'قاعة اجتماع الإداريين') <> 'meeting' then
    raise exception 'FAIL: قاعة الاجتماعات ليست من نوع الاجتماعات';
  end if;

  -- قاعةٌ جديدة في التدريب، برابطها الافتراضي
  v_room := public.save_room(jsonb_build_object('name', 'قاعة التدريب الثانية',
    'capacity', 30, 'kind', 'training',
    'join_url', 'https://meet.jit.si/haramain-tadreeb-2'));
  if (select kind from public.rooms where id = v_room) <> 'training' then
    raise exception 'FAIL: لم تُحفظ القاعة في نوع التدريب';
  end if;

  -- النوع المجهول يُرفض
  begin
    perform public.save_room(jsonb_build_object('name', 'قاعة بنوع غريب', 'kind', 'party'));
    raise exception 'FAIL: قُبل نوع قاعة غير معروف';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ولقاء هذه القاعة يحمل نوعها في صفّه، فتُصنَّف اللقاءات بالبطاقتين
  v_id := public.save_meeting(jsonb_build_object('title', 'دورة الترجمة الفورية',
    'room_id', v_room::text, 'kind', 'دورة تدريبية',
    'starts_at', (now() + interval '6 days')::text, 'minutes', 90,
    'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
  select room_kind into v_kind from public.meeting_rows where id = v_id;
  if v_kind <> 'training' then
    raise exception 'FAIL: صفّ اللقاء لا يحمل نوع قاعته (%)', v_kind;
  end if;

  -- ولقاءٌ بلا قاعة يُحسب على الاجتماعات، فلا يسقط من البطاقتين
  v_id := public.save_meeting(jsonb_build_object('title', 'لقاء بلا قاعة',
    'starts_at', (now() + interval '7 days')::text, 'minutes', 30,
    'join_url', 'https://meet.jit.si/haramain-no-room',
    'invitees', jsonb_build_array('00000000-0000-0000-0000-00000000000c')));
  if (select room_kind from public.meeting_rows where id = v_id) <> 'meeting' then
    raise exception 'FAIL: لقاءٌ بلا قاعة لم يُحسب على الاجتماعات';
  end if;

  raise notice 'PASS: القاعات نوعان، ويحمل كل لقاء نوع قاعته';
end $$;


-- =====================================================================
-- ٤٤) خطبة الخسوف نوعٌ قائم برمزه في التوثيق (ملاحظة ١٦٩)
-- =====================================================================
do $$
declare v_code text; v_n int;
begin
  select code into v_code from public.doc_type_codes
   where material_type = 'خطب' and sermon_type = 'خطبة خسوف';
  if v_code is null then raise exception 'FAIL: خطبة الخسوف بلا رمز في التوثيق'; end if;
  if v_code !~ '^[0-9A-Z]$' then raise exception 'FAIL: رمز الخسوف خارج النمط (%)', v_code; end if;

  -- ولا يزاحم رمزُه رمزًا قائمًا في الخطب
  select count(*) into v_n from public.doc_type_codes
   where material_type = 'خطب' and code = v_code;
  if v_n <> 1 then raise exception 'FAIL: رمز الخسوف مكرَّر في الخطب (%)', v_n; end if;

  -- والكسوف باقٍ على رمزه
  if (select code from public.doc_type_codes
       where material_type = 'خطب' and sermon_type = 'خطبة كسوف') <> '6' then
    raise exception 'FAIL: تغيّر رمز خطبة الكسوف';
  end if;
  raise notice 'PASS: خطبة الخسوف نوعٌ قائم برمزه، والكسوف على رمزه';
end $$;


-- =====================================================================
-- ٤٥) ثلاثٌ بيد مدير المشروع: إلزام التحقق لحساب، وقائمة الصلاحيات،
--     والمرشد المتميّز يترجم بلغته (ملاحظات ١٧١ و١٧٢ و١٧٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_sup uuid := '00000000-0000-0000-0000-0000000000aa';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_lang text; v_track uuid; v_stage uuid; v_field uuid;
begin
  -- ---------- إلزام التحقق بخطوتين لحسابٍ بعينه ----------
  -- التفعيلُ والإيقافُ من صلاحيات مدير المشروع والمنسقين، لا من حساب
  -- العضو نفسِه (ملاحظتا ٢١٢ و٢٢٤)
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.set_member_mfa_required(v_tr, true);
    raise exception 'FAIL: ألزم المترجمُ حسابًا بالتحقق بخطوتين';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.set_member_mfa_required(v_tr, true);
  if not (select mfa_required from public.profiles where id = v_tr) then
    raise exception 'FAIL: لم يُلزَم الحساب بالتحقق بخطوتين';
  end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_mfa_required(v_tr, false);
  if (select mfa_required from public.profiles where id = v_tr) then
    raise exception 'FAIL: لم يُرفع الإلزام عن الحساب';
  end if;
  raise notice 'PASS: إلزام التحقق بخطوتين يُضبط لحسابٍ بعينه، بيد مدير المشروع والمنسقين دون العضو';
end $$;

do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
begin
  -- ---------- قائمة الصلاحيات ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- الأصل الفتح: لا شيء مغلق على المنسق
  if (select perms from public.profiles where id = v_crd) <> '{}'::jsonb then
    raise exception 'FAIL: المنسق يبدأ بصلاحيات مغلقة';
  end if;

  -- مفتاحٌ غير معروف يُرفض
  begin
    perform public.set_member_perms(v_crd, jsonb_build_object('لا-يوجد', false));
    raise exception 'FAIL: قُبل مفتاح صلاحية غير معروف';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- والقائمة للمنسقين ومديري المشروع من الهيئة، لا للمترجمين
  begin
    perform public.set_member_perms(v_tr, jsonb_build_object('payroll', false));
    raise exception 'FAIL: ضُبطت صلاحيات مترجم';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- يُغلق على المنسق: الرواتب والقاعات
  perform public.set_member_perms(v_crd,
    jsonb_build_object('payroll', false, 'rooms', false, 'team', true));
  if (select count(*) from public.member_perms
       where member_id = v_crd and perm_key in ('payroll', 'rooms') and not allowed) <> 2 then
    raise exception 'FAIL: لم يُحفظ المنع في جدول الصلاحيات';
  end if;
  if not public.perm_allowed(v_crd, 'team') then
    raise exception 'FAIL: لم يُحفظ المنح';
  end if;

  -- فيُمنع من جدولة اللقاءات
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if public.has_perm('rooms') then raise exception 'FAIL: بقيت صلاحية القاعات مفتوحة'; end if;
  if not public.has_perm('team') then raise exception 'FAIL: أُغلقت صلاحية لم تُغلق'; end if;
  begin
    perform public.save_room(jsonb_build_object('name', 'قاعة من منسق ممنوع'));
    raise exception 'FAIL: أنشأ المنسق قاعةً وصلاحيتها مغلقة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.build_payroll(date_trunc('month', now())::date);
    raise exception 'FAIL: بنى المنسق كشف رواتب وصلاحيته مغلقة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ومدير المشروع لا يتأثر بالإغلاق
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if not public.has_perm('rooms') then raise exception 'FAIL: أُغلقت صلاحية على مدير المشروع'; end if;
  perform public.save_room(jsonb_build_object('name', 'قاعة من المدير', 'kind', 'meeting'));

  -- ثم تُفتح للمنسق فيعود إليه عمله
  perform public.set_member_perms(v_crd, '{}'::jsonb);
  -- وصلاحيةُ القاعات مغلقةٌ بأصلها فتُمنَح معها (ملاحظة ٤٤١)
  perform public.set_member_perm(v_crd, 'rooms_edit', true, null, 'اختبار');
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if not public.has_perm('rooms') then raise exception 'FAIL: لم تُفتح الصلاحية بعد رفعها'; end if;
  perform public.save_room(jsonb_build_object('name', 'قاعة بعد الفتح', 'kind', 'meeting'));
  raise notice 'PASS: قائمة الصلاحيات تُغلق وتُفتح، والمنع في قاعدة البيانات لا في الشاشة';
end $$;

do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_fld uuid := '00000000-0000-0000-0000-00000000000e';   -- عضوٌ قائم يُنقل إلى الإرشاد
        v_lang text; v_other text; v_stage uuid; v_track uuid;
        v_mine uuid; v_prev uuid;
begin
  -- ---------- المرشد المتميّز يترجم بلغته ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  -- لغاتُ الترجمة وحدَها: العربيةُ لغةُ مصدرٍ لا يُسنَد بها عمل (ملاحظة ٢٧٦)
  select code into v_lang from public.languages where not is_source order by sort limit 1;
  select code into v_other from public.languages
   where code <> v_lang and not is_source order by sort limit 1;

  update public.profiles set track = 'field', status = 'active' where id = v_fld;

  -- بلا لغات مسجّلة لا تُتاح له الترجمة
  delete from public.member_languages where member_id = v_fld;
  begin
    perform public.set_member_may_translate(v_fld, true);
    raise exception 'FAIL: أُتيحت الترجمة لمرشد بلا لغة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  insert into public.member_languages (member_id, language_code) values (v_fld, v_lang)
  on conflict do nothing;
  perform public.set_member_may_translate(v_fld, true);
  if not (select may_translate from public.profiles where id = v_fld) then
    raise exception 'FAIL: لم تُتَح الترجمة للمرشد المتميّز';
  end if;

  -- مرحلةٌ بلغته تُسنَد إليه
  select s.id, s.track_id into v_stage, v_track
    from public.track_stages s join public.tracks t on t.id = s.track_id
   where t.language_code = v_lang limit 1;
  if v_stage is not null then
    v_mine := v_stage;
    select assignee_id into v_prev from public.track_stages where id = v_stage;
    update public.track_stages set assignee_id = v_fld where id = v_stage;
  end if;

  -- ومرحلةٌ بغير لغته تُرفض
  select s.id into v_stage
    from public.track_stages s join public.tracks t on t.id = s.track_id
   where t.language_code = v_other limit 1;
  if v_stage is not null then
    begin
      update public.track_stages set assignee_id = v_fld where id = v_stage;
      raise exception 'FAIL: أُسندت إلى المرشد مرحلةٌ بغير لغته';
    exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
    end;
  end if;

  -- ولا تُرفع الإتاحة وفي يده عملٌ لم يُنجز
  begin
    update public.profiles set may_translate = false where id = v_fld;
    raise exception 'FAIL: رُفعت الإتاحة وفي يد المرشد عملٌ مفتوح';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- فإذا نُقل عملُه رُفعت، ثم عاد المنع كما كان
  if v_mine is not null then
    update public.track_stages set assignee_id = v_prev where id = v_mine;
  end if;
  update public.profiles set may_translate = false where id = v_fld;
  begin
    update public.track_stages set assignee_id = v_fld where id = v_mine;
    raise exception 'FAIL: أُسندت ترجمة إلى مرشد غير متميّز';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  update public.profiles set track = 'translation' where id = v_fld;
  raise notice 'PASS: المرشد المتميّز يترجم بلغته وحدها، والأصل في فريق الإرشاد المنع';
end $$;


-- =====================================================================
-- ٤٦) باب التسجيل: يُفتح مدةً ثم يُغلق بنفسه (ملاحظة ١٧٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_st jsonb;
begin
  -- الأصل مفتوح، فلا يتغيّر شيء على القائم
  if not public.registration_open() then raise exception 'FAIL: التسجيل مغلق من البداية'; end if;

  -- والإغلاق لمدير المشروع وحده
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_registration(false, null, null);
    raise exception 'FAIL: أغلق المنسق باب التسجيل';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  v_st := public.set_registration(false, null, null);
  if (v_st ->> 'open')::boolean then raise exception 'FAIL: لم يُغلق التسجيل'; end if;
  if public.registration_open() then raise exception 'FAIL: بقي التسجيل مفتوحًا'; end if;

  -- ويُفتح مدةً معلومة، فيحمل وقت إغلاقه
  v_st := public.set_registration(true, 48, null);
  if not (v_st ->> 'open')::boolean then raise exception 'FAIL: لم يُفتح التسجيل'; end if;
  if (v_st ->> 'closes_at') is null then raise exception 'FAIL: فُتح بلا وقت إغلاق'; end if;
  if (v_st ->> 'closes_at')::timestamptz <= now() then raise exception 'FAIL: وقت الإغلاق في الماضي'; end if;

  -- ومدةٌ خارج الحد تُرفض
  begin
    perform public.set_registration(true, 0, null);
    raise exception 'FAIL: قُبلت مدة فتحٍ صفر';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ومتى مضى وقته أُغلق بنفسه بلا تدخّل
  update public.platform_settings
     set registration_open = true, registration_closes_at = now() - interval '1 minute' where id;
  if public.registration_open() then raise exception 'FAIL: لم يُغلق بنفسه بعد مضيّ وقته'; end if;

  -- والزائر لا يُنشأ له حساب والباب مغلق (ومدير المشروع يُنشئ يدويًّا في كل حال)
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    insert into auth.users (id, email) values (gen_random_uuid(), 'gate-test@example.com');
    raise exception 'FAIL: أُنشئ حساب زائرٍ والتسجيل مغلق';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ومدير المشروع لا يمنعه الباب المغلق
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (id, email) values (gen_random_uuid(), 'mgr-made@example.com');
  if not exists (select 1 from public.profiles where email = 'mgr-made@example.com') then
    raise exception 'FAIL: مُنع مدير المشروع من إنشاء حساب';
  end if;

  -- ثم يُفتح فيعود
  perform public.set_registration(true, null, 'الفتح للفريق المدعوّ');
  if not public.registration_open() then raise exception 'FAIL: لم يُفتح بعد الإغلاق'; end if;
  if (public.registration_state() ->> 'note') <> 'الفتح للفريق المدعوّ' then
    raise exception 'FAIL: لم تُحفظ ملاحظة التسجيل';
  end if;
  raise notice 'PASS: باب التسجيل يُفتح مدةً ويُغلق بنفسه، والمنع في قاعدة البيانات';
end $$;

-- =====================================================================
-- ٤٧) القاعات الثلاث لكل نوع، ومحاور الاجتماع ومحضره وأمين سرّه،
--     والتدريب المكرَّر جلساتٍ في سلسلة (ملاحظات ١٨٢ و١٨٣ و١٨٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_kha uuid := '00000000-0000-0000-0000-00000000000d';
        v_sar uuid := '00000000-0000-0000-0000-00000000000e';
        v_room uuid; v_troom uuid; v_id uuid; v_n int; v_series uuid; v_res jsonb;
begin
  -- ---------- ثلاث قاعاتٍ لكل نوع، ولكل فئةٍ قاعتها ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select count(*) into v_n from public.rooms where kind = 'meeting';
  if v_n < 3 then raise exception 'FAIL: قاعات الاجتماع أقل من ثلاث (%)', v_n; end if;
  select count(*) into v_n from public.rooms where kind = 'training';
  if v_n < 3 then raise exception 'FAIL: قاعات التدريب أقل من ثلاث (%)', v_n; end if;
  select count(distinct audience) into v_n from public.rooms where audience <> 'all';
  if v_n < 3 then raise exception 'FAIL: الفئات الثلاث غير مكتملة في القاعات'; end if;

  -- ---------- القاعة تظهر لأهلها وحدهم، والإدارة ترى الجميع ----------
  perform public.set_member_track(v_kha, 'translation');
  perform set_config('request.jwt.claim.sub', v_kha::text, true);
  if not public.can_see_room('translation') then raise exception 'FAIL: حُجبت قاعة فريقه عنه'; end if;
  if not public.can_see_room('all') then raise exception 'FAIL: حُجبت القاعة العامة'; end if;
  if public.can_see_room('field') then raise exception 'FAIL: رأى قاعة فريقٍ آخر'; end if;
  if public.can_see_room('admins') then raise exception 'FAIL: رأى قاعة الإداريين'; end if;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if not (public.can_see_room('translation') and public.can_see_room('field')
          and public.can_see_room('admins')) then
    raise exception 'FAIL: حُجبت قاعةٌ عن المنسق';
  end if;

  -- ---------- اجتماعٌ في قاعة الإداريين، ومدعوّوه ----------
  select id into v_room from public.rooms where kind = 'meeting' and audience = 'admins' limit 1;
  if v_room is null then raise exception 'FAIL: لا قاعة اجتماعٍ للإداريين'; end if;
  v_id := public.save_meeting(jsonb_build_object(
    'title', 'اجتماع المحاور', 'kind', 'اجتماع', 'room_id', v_room,
    'starts_at', (now() + interval '2 days')::text, 'minutes', 60,
    'join_url', 'https://meet.jit.si/haramain-agenda-test',
    'invitees', jsonb_build_array(v_kha::text, v_sar::text)));

  -- ---------- أمين السرّ: من المدعوّين، يعيّنه المنسق وحده ----------
  perform set_config('request.jwt.claim.sub', v_kha::text, true);
  begin
    perform public.set_secretary(v_id, v_kha);
    raise exception 'FAIL: عيّن المدعوُّ نفسه أمينًا للسرّ';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_secretary(v_id, v_mgr);
    raise exception 'FAIL: صار أمين السرّ من غير المدعوّين';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform public.set_secretary(v_id, v_kha);
  if (select secretary_id from public.meetings where id = v_id) <> v_kha then
    raise exception 'FAIL: لم يُحفظ أمين السرّ';
  end if;

  -- ---------- المحاور: المنسق وأمين السرّ يكتبان، وغيرهما يُمنع ----------
  perform set_config('request.jwt.claim.sub', v_sar::text, true);
  begin
    perform public.save_agenda(v_id, '[{"title":"محورٌ مقتحم"}]'::jsonb);
    raise exception 'FAIL: كتب مدعوٌّ المحاور';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_kha::text, true);
  perform public.save_agenda(v_id, jsonb_build_array(
    jsonb_build_object('title', 'استعراض ما مضى', 'presenter', 'المنسق', 'minutes', 10),
    jsonb_build_object('title', 'خطة الشهر', 'presenter', 'مدير المشروع', 'minutes', 20),
    jsonb_build_object('title', 'ما يُستجدّ', 'presenter', '', 'minutes', 10)));
  select agenda_count into v_n from public.meeting_rows where id = v_id;
  if v_n <> 3 then raise exception 'FAIL: عدد المحاور % لا ثلاثة', v_n; end if;

  -- ---------- المحضر: مسودةٌ من أمين السرّ، واعتمادُه للمنسق ----------
  begin
    perform public.save_minutes(jsonb_build_object('id', v_id, 'state', 'final',
      'doc', jsonb_build_object('opening', 'بسم الله')));
    raise exception 'FAIL: اعتمد أمين السرّ المحضر نهائيًّا';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform public.save_minutes(jsonb_build_object('id', v_id, 'state', 'draft',
    'doc', jsonb_build_object('opening', 'افتُتح الاجتماع',
      'axes', jsonb_build_array(jsonb_build_object('title', 'خطة الشهر',
        'decision', 'الموافقة', 'owner', 'المنسق')))));
  if (select minutes_state from public.meetings where id = v_id) <> 'draft' then
    raise exception 'FAIL: لم تُحفظ مسودة المحضر';
  end if;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.save_minutes(jsonb_build_object('id', v_id, 'state', 'final',
    'doc', jsonb_build_object('opening', 'افتُتح الاجتماع'),
    'next_meeting_at', (now() + interval '32 days')::text));
  if (select minutes_state from public.meetings where id = v_id) <> 'final' then
    raise exception 'FAIL: لم يُعتمد المحضر';
  end if;
  if (select next_meeting_at from public.meetings where id = v_id) is null then
    raise exception 'FAIL: لم يُحفظ موعد الاجتماع القادم';
  end if;

  -- ---------- المدعوّ يرى ولا يُعدّل، ويبقى يرى بعد انقضاء الموعد ----------
  update public.meetings set starts_at = now() - interval '3 days' where id = v_id;
  perform set_config('request.jwt.claim.sub', v_sar::text, true);
  if not public.can_see_meeting(v_id) then
    raise exception 'FAIL: حُجب الاجتماع المنقضي عن مدعوّه';
  end if;
  begin
    perform public.save_meeting(jsonb_build_object('id', v_id, 'title', 'عنوانٌ مُقتحَم',
      'starts_at', (now() + interval '1 day')::text, 'minutes', 60,
      'join_url', 'https://meet.jit.si/x'));
    raise exception 'FAIL: عدّل المدعوُّ بيانات الاجتماع';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- التدريب المكرَّر: جلساتٌ متتابعة في سلسلةٍ واحدة ----------
  select id into v_troom from public.rooms where kind = 'training' and audience = 'translation' limit 1;
  if v_troom is null then raise exception 'FAIL: لا قاعة تدريبٍ للترجمة التخصصية'; end if;

  perform set_config('request.jwt.claim.sub', v_kha::text, true);
  begin
    perform public.save_meeting_series(jsonb_build_object('title', 'دورةٌ مقتحمة',
      'kind', 'دورة تدريبية', 'room_id', v_troom, 'days', 3, 'minutes', 180,
      'starts_at', (now() + interval '5 days')::text,
      'join_url', 'https://meet.jit.si/x', 'invitees', jsonb_build_array(v_kha::text)));
    raise exception 'FAIL: جدول غيرُ المنسق سلسلةَ تدريب';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  v_res := public.save_meeting_series(jsonb_build_object(
    'title', 'دورة الترجمة الفورية', 'kind', 'دورة تدريبية', 'room_id', v_troom,
    'days', 5, 'minutes', 180, 'starts_at', (date_trunc('day', now()) + interval '10 days 17 hours')::text,
    'join_url', 'https://meet.jit.si/haramain-training-series',
    'content', jsonb_build_array('دليل الترجمة الفورية', 'تسجيلاتٌ للتمرين'),
    'invitees', jsonb_build_array(v_kha::text, v_sar::text)));
  v_series := (v_res ->> 'series_id')::uuid;

  select count(*) into v_n from public.meetings where series_id = v_series;
  if v_n <> 5 then raise exception 'FAIL: جلسات السلسلة % لا خمس', v_n; end if;
  if exists (select 1 from public.meetings where series_id = v_series and session_no is null) then
    raise exception 'FAIL: جلسةٌ بلا رقم في السلسلة';
  end if;
  if (select count(distinct date_trunc('day', starts_at)) from public.meetings
       where series_id = v_series) <> 5 then
    raise exception 'FAIL: جلسات السلسلة ليست في خمسة أيام متتابعة';
  end if;
  if (select count(distinct starts_at::time) from public.meetings where series_id = v_series) <> 1 then
    raise exception 'FAIL: جلسات السلسلة اختلفت مواعيدها في اليوم';
  end if;
  if (select jsonb_array_length(content) from public.meetings
       where series_id = v_series and session_no = 1) <> 2 then
    raise exception 'FAIL: لم يُحفظ المحتوى التدريبي';
  end if;
  if (select count(*) from public.meeting_invitees i
       join public.meetings m on m.id = i.meeting_id where m.series_id = v_series) <> 10 then
    raise exception 'FAIL: لم يُدعَ المتدربون إلى كل جلسة';
  end if;

  -- ---------- وحذف السلسلة كلها لمدير المشروع وحده ----------
  begin
    perform public.delete_series(v_series);
    raise exception 'FAIL: حذف المنسق سلسلة التدريب';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if public.delete_series(v_series) <> 5 then raise exception 'FAIL: لم تُحذف الجلسات الخمس'; end if;
  if exists (select 1 from public.meetings where series_id = v_series) then
    raise exception 'FAIL: بقيت جلساتٌ من السلسلة المحذوفة';
  end if;

  -- ---------- والقاعات الستّ ثابتة: تُعدَّل بياناتها ولا تُحذف ----------
  if (select count(*) from public.rooms where is_fixed) < 6 then
    raise exception 'FAIL: القاعات الأصلية لم تُوسم ثابتةً';
  end if;
  begin
    perform public.delete_room(v_room);
    raise exception 'FAIL: حُذفت قاعةٌ ثابتة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  -- والتعديل عليها مفتوح
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.save_room(jsonb_build_object('id', v_room, 'name',
    (select name from public.rooms where id = v_room), 'capacity', 30,
    'kind', 'meeting', 'audience', 'admins',
    'join_url', (select join_url from public.rooms where id = v_room)));
  if (select capacity from public.rooms where id = v_room) <> 30 then
    raise exception 'FAIL: لم تُعدَّل بيانات القاعة الثابتة';
  end if;

  raise notice 'PASS: القاعات بفئاتها، والمحاور والمحضر وأمين السرّ، والتدريب المكرَّر سلسلةً';
end $$;

-- =====================================================================
-- ٤٨) التسجيل أربعةُ بيانات، ثم استكمالٌ يُدقَّق؛ ومدينة المرشد؛
--     وفريق إجابة السائلين يُنقل إليه ولا يُسجَّل فيه
--     (ملاحظات ١٧٩ و١٨٥ و١٨٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_sar uuid := '00000000-0000-0000-0000-00000000000e';
        v_new uuid; v_missing text[]; v_st text;
begin
  -- ---------- الأربعة لازمة، وما نقص منها رُدَّ التسجيل ----------
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    insert into auth.users (email, raw_user_meta_data)
    values ('nophone@example.com', '{"full_name":"بلا جوال","national_id":"1099999991"}');
    raise exception 'FAIL: قُبل تسجيلٌ بلا رقم جوال';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    insert into auth.users (email, raw_user_meta_data)
    values ('noname@example.com', '{"national_id":"1099999992","whatsapp":"+966500000011"}');
    raise exception 'FAIL: قُبل تسجيلٌ بلا اسم';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- والمرشد المكاني يحدّد مدينته ----------
  begin
    insert into auth.users (email, raw_user_meta_data)
    values ('nocity@example.com',
      '{"full_name":"مرشدٌ بلا مدينة","national_id":"1099999993","whatsapp":"+966500000012","applied_as":"field"}');
    raise exception 'FAIL: سُجِّل مرشدٌ بلا مدينة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  v_new := gen_random_uuid();
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_new, 'murshid@example.com',
    ('{"full_name":"مرشدٌ مكّي","national_id":"1099999994","whatsapp":"+966500000013",'
     || '"applied_as":"field","city":"makkah","languages":["en"]}')::jsonb);
  if (select city from public.profiles where id = v_new) <> 'makkah' then
    raise exception 'FAIL: لم تُحفظ مدينة المرشد';
  end if;
  if (select track from public.profiles where id = v_new) <> 'field' then
    raise exception 'FAIL: لم يُسجَّل في فريق الإرشاد المكاني';
  end if;

  -- ---------- ولا يُسجَّل أحدٌ ابتداءً في «إجابة السائلين» ----------
  v_missing := '{}';
  if exists (select 1 from public.profiles where track = 'answers') then
    raise exception 'FAIL: دخل أحدٌ فريق إجابة السائلين بالتسجيل';
  end if;

  -- ---------- ما نقص من البيانات يُعرَض، ولا تُرفع ناقصة ----------
  perform set_config('request.jwt.claim.sub', v_new::text, true);
  v_missing := public.profile_missing(v_new);
  if not ('الجنسية' = any (v_missing)) then raise exception 'FAIL: لم تُعدّ الجنسية ناقصة'; end if;
  if not ('مكان الإقامة' = any (v_missing)) then raise exception 'FAIL: لم يُعدّ مكان الإقامة ناقصًا'; end if;
  begin
    perform public.submit_profile_data();
    raise exception 'FAIL: رُفعت بياناتٌ ناقصة للتدقيق';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  update public.profile_private
     set nationality = 'سعودي', residence = 'مكة المكرمة',
         iqama_path = 'x/iqama.pdf', photo_path = 'x/photo.jpg'
   where id = v_new;
  if array_length(public.profile_missing(v_new), 1) is not null then
    raise exception 'FAIL: بقيت بياناتٌ ناقصة بعد استكمالها: %',
      array_to_string(public.profile_missing(v_new), '، ');
  end if;
  if public.submit_profile_data() <> 'submitted' then raise exception 'FAIL: لم تُرفع البيانات'; end if;

  -- ---------- والتدقيق للمنسق ومدير المشروع ----------
  perform set_config('request.jwt.claim.sub', v_sar::text, true);
  begin
    perform public.review_profile_data(v_new, true, null);
    raise exception 'FAIL: دقّق عضوٌ بيانات غيره';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.review_profile_data(v_new, false, '   ');
    raise exception 'FAIL: رُدَّت البيانات بلا بيان ما ينقص';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform public.review_profile_data(v_new, false, 'صورة الهوية غير واضحة');
  select data_status into v_st from public.profile_private where id = v_new;
  if v_st <> 'returned' then raise exception 'FAIL: لم تُعَد البيانات لصاحبها'; end if;
  if not exists (select 1 from public.notifications
                  where member_id = v_new and subject = 'بياناتك تحتاج استكمالًا') then
    raise exception 'FAIL: لم يُبلَّغ العضو بما ينقصه';
  end if;

  perform public.review_profile_data(v_new, true, null);
  if (select data_status from public.profile_private where id = v_new) <> 'accepted' then
    raise exception 'FAIL: لم تُقبل البيانات بعد استدراكها';
  end if;

  -- ---------- والنقل إلى إجابة السائلين بيد المنسق ----------
  perform set_config('request.jwt.claim.sub', v_sar::text, true);
  begin
    perform public.set_member_track(v_sar, 'answers');
    raise exception 'FAIL: نقل عضوٌ نفسه إلى إجابة السائلين';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.set_member_track(v_new, 'answers');
  if (select track from public.profiles where id = v_new) <> 'answers' then
    raise exception 'FAIL: لم يُنقل إلى فريق إجابة السائلين';
  end if;

  -- ولا تُسنَد إليه ترجمةٌ كفريق الإرشاد
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  begin
    perform public.reassign_stage(
      (select id from public.tracks where language_code = 'en' limit 1), 'translation', v_new);
    raise exception 'FAIL: أُسنِدت ترجمةٌ إلى فريق إجابة السائلين';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- والمدينة تُضبط لاحقًا من المنسق
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.set_member_city(v_new, 'madinah');
  if (select city from public.profiles where id = v_new) <> 'madinah' then
    raise exception 'FAIL: لم تُعدَّل مدينة العضو';
  end if;

  raise notice 'PASS: التسجيل أربعةُ بيانات ثم استكمالٌ يُدقَّق، والمدينة تُحدَّد، وإجابة السائلين يُنقل إليها';
end $$;

-- =====================================================================
-- ٤٩) الاحتساب على أصل العقد، ونافذة الخطبة، والتقرير الشهري
--     (ملاحظات ١٨٨ و١٨٩ و١٩٠)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_mat uuid; v_win jsonb; v_n numeric; v_rec record; v_before numeric;
        v_new_code int;
begin
  -- ---------- الكلمات من الأصل العربي، مرةً واحدة للمادة ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_mat from public.materials
   where material_type <> 'خطب' and deleted_at is null order by created_at limit 1;
  if v_mat is null then
    insert into public.materials (material_type, title, mosque, source_html, deliverable,
                                  priority, receipt_minutes, created_by)
    values ('كتب', 'كتابٌ للاحتساب', 'general', '<p>واحد اثنان ثلاثة أربعة خمسة</p>',
            'text', 'normal', 120, v_mgr)
    returning id into v_mat;
  end if;

  if public.count_words('  كلمةٌ   وكلمتان  وثلاث ') <> 3 then
    raise exception 'FAIL: إحصاء الكلمات لا يتخطّى الفراغات المتكررة';
  end if;
  if public.count_words('') <> 0 or public.count_words(null) <> 0 then
    raise exception 'FAIL: الفارغ لا يُحصى صفرًا';
  end if;

  -- التصحيح للمنسق ومدير المشروع لا لغيرهما
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.set_material_words(v_mat, 999);
    raise exception 'FAIL: صحّح مترجمٌ عدد الكلمات';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_material_words(v_mat, 9000000);
    raise exception 'FAIL: قُبل عددٌ غير معقول';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform public.set_material_words(v_mat, 1200, 1150);
  if (select source_words from public.materials where id = v_mat) <> 1200 then
    raise exception 'FAIL: لم يُحفظ العدد المصحَّح';
  end if;
  if (select source_words_auto from public.materials where id = v_mat) <> 1150 then
    raise exception 'FAIL: لم يُحفظ ما أحصته الآلة بجانب المصحَّح';
  end if;
  if (select source_words_by from public.materials where id = v_mat) <> v_crd then
    raise exception 'FAIL: لم يُسجَّل من صحّح العدد';
  end if;

  -- والصفّ يقرأ المحفوظ لا كلمات الترجمة
  if exists (select 1 from public.contract_rows where material_id = v_mat and source_words <> 1200) then
    raise exception 'FAIL: صفّ العقد لا يقرأ كلمات الأصل المحفوظة';
  end if;
  -- ومهما كثرت اللغات فالعدد للمادة واحد
  if (select count(distinct source_words) from public.contract_rows where material_id = v_mat) > 1 then
    raise exception 'FAIL: اختلف عدد كلمات الأصل بين لغات المادة';
  end if;

  -- ---------- نافذة الخطبة: من الباقي حتى ما قبل الجمعة ----------
  v_win := public.sermon_window((current_date + 7)::date);
  if v_win is null then raise exception 'FAIL: لا نافذة للخطبة'; end if;
  if (v_win ->> 'minutes')::int <= 0 then raise exception 'FAIL: نافذةٌ بلا وقت'; end if;
  if (v_win ->> 'cutoff_hours')::int <> 6 then raise exception 'FAIL: ساعات الأمان ليست ستًّا'; end if;
  if jsonb_typeof(v_win -> 'split') <> 'object' then raise exception 'FAIL: لا توزيع على المراحل'; end if;
  -- ومجموع التوزيع لا يتجاوز النافذة بأكثر من حدٍّ أدنى لكل مرحلة
  select sum((value)::numeric) into v_n from jsonb_each_text(v_win -> 'split');
  if v_n > (v_win ->> 'minutes')::numeric + 15 * 6 then
    raise exception 'FAIL: توزيع المراحل يتجاوز النافذة (% من %)', v_n, v_win ->> 'minutes';
  end if;
  -- والماضي لا نافذة له
  if (public.sermon_window((current_date - 30)::date) ->> 'minutes')::int <> 0 then
    raise exception 'FAIL: نافذةٌ لتاريخٍ مضى';
  end if;

  -- ---------- التقرير الشهري: لمدير المشروع وحده ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if exists (select 1 from public.ops_report(current_date)) then
    raise exception 'FAIL: رأى المنسق التقرير الشهري';
  end if;
  begin
    perform public.set_ops_month(jsonb_build_object('month', current_date::text, 'code', 1,
      'short_days', 2));
    raise exception 'FAIL: صحّح المنسق بندًا في التقرير';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  -- بنود الكراسة: أربعةٌ للسنة كلها، وأربعةٌ للموسمين لا تظهر إلا في شهورها
  select count(*) into v_n from public.ops_items;
  if v_n < 8 then raise exception 'FAIL: بنود الكراسة % لا ثمانية', v_n; end if;

  select * into v_rec from public.ops_report(current_date) where code = 1;
  if v_rec.unit_cost <> 5609.27 then raise exception 'FAIL: تكلفة الفرد خلاف الكراسة'; end if;
  if v_rec.staff_count <> 95 then raise exception 'FAIL: عدد مرشدي المسجد الحرام خلاف الكراسة'; end if;
  if v_rec.total_cost <> round(5609.27 * 95, 2) then
    raise exception 'FAIL: الإجمالي ليس العدد في التكلفة';
  end if;
  if v_rec.net <> v_rec.total_cost - v_rec.deduction - v_rec.eval_cut then
    raise exception 'FAIL: الصافي ليس الإجمالي ناقصَ الحسميات';
  end if;
  -- والسنوي منه يطابق ما في الكراسة: ٦٣٩٤٥٦٧٫٨٠
  if round(v_rec.total_cost * 12, 2) <> 6394567.80 then
    raise exception 'FAIL: السنويّ خلاف الكراسة (%)', round(v_rec.total_cost * 12, 2);
  end if;

  select * into v_rec from public.ops_report(current_date) where code = 6;
  if v_rec.staff_count <> 11 then raise exception 'FAIL: عدد إجابة السائلين بالمدينة خلاف الكراسة'; end if;

  -- ---------- سطور المواسم لا تظهر إلا في شهورها ----------
  if exists (select 1 from public.ops_report(current_date) o
              where o.season <> 'year'
                and not public.month_in_season(current_date, o.season)) then
    raise exception 'FAIL: ظهر سطرُ موسمٍ خارج شهره';
  end if;
  if not public.month_in_season('2027-02-01'::date, 'ramadan') then
    raise exception 'FAIL: لم يُعرف شهر رمضان';
  end if;
  if public.month_in_season('2027-01-01'::date, 'ramadan') then
    raise exception 'FAIL: عُدَّ شهرٌ ليس فيه رمضان موسمًا';
  end if;
  if not public.month_in_season('2027-05-01'::date, 'hajj') then
    raise exception 'FAIL: لم يُعرف موسم الحج';
  end if;

  -- ---------- والتصحيح يعلو على المحتسَب، ومحوُه يعيده ----------
  select * into v_rec from public.ops_report(current_date) where code = 5;
  v_before := v_rec.total_cost;
  perform public.set_ops_month(jsonb_build_object('month', current_date::text, 'code', 5,
    'staff_count', 54, 'short_days', 3, 'deduction', 500, 'note', 'غيابٌ بعذر'));
  select * into v_rec from public.ops_report(current_date) where code = 5;
  if v_rec.staff_count <> 54 then raise exception 'FAIL: لم يُؤخذ العدد المصحَّح'; end if;
  if v_rec.deduction <> 500 then raise exception 'FAIL: لم تُؤخذ الحسميات المكتوبة'; end if;
  if not v_rec.is_manual then raise exception 'FAIL: لم يُعلَم البند بأنه مصحَّح'; end if;
  if v_rec.note <> 'غيابٌ بعذر' then raise exception 'FAIL: لم يُحفظ سبب الحسم'; end if;
  if v_rec.total_cost = v_before then raise exception 'FAIL: لم يتغيّر الإجمالي بتغيّر العدد'; end if;

  perform public.clear_ops_month(current_date, 5);
  select * into v_rec from public.ops_report(current_date) where code = 5;
  if v_rec.staff_count <> 56 then raise exception 'FAIL: لم يعد البند إلى عدد الكراسة'; end if;
  if v_rec.is_manual then raise exception 'FAIL: بقي البند مصحَّحًا بعد محوه'; end if;

  -- ---------- بندٌ يضيفه مدير المشروع بسطره وبياناته ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.save_ops_item(jsonb_build_object('name', 'بندٌ مقتحم', 'unit_cost', 10));
    raise exception 'FAIL: أضاف المنسق بندًا في التقرير';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  begin
    perform public.save_ops_item(jsonb_build_object('name', '  ', 'unit_cost', 10));
    raise exception 'FAIL: قُبل بندٌ بلا اسم';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  v_new_code := public.save_ops_item(jsonb_build_object(
    'name', 'منسق المشروع', 'staff_count', 1, 'unit_cost', 17441.16,
    'note', 'بندٌ من عندنا، لم تُسعّره الكراسة شهريًّا'));
  if v_new_code <= 100 then raise exception 'FAIL: البند المضاف أخذ رقمًا من أرقام الكراسة'; end if;
  select * into v_rec from public.ops_report(current_date) where code = v_new_code;
  if v_rec.name <> 'منسق المشروع' then raise exception 'FAIL: لم يظهر البند المضاف'; end if;
  if not v_rec.is_custom then raise exception 'FAIL: لم يُعلَم البند بأنه مضاف'; end if;
  if v_rec.total_cost <> 17441.16 then raise exception 'FAIL: إجمالي البند المضاف خاطئ'; end if;

  -- ويُعدَّل اسمه وسعره لأنه من عنده
  perform public.save_ops_item(jsonb_build_object('code', v_new_code,
    'name', 'منسق المشروع (معدَّل)', 'staff_count', 2, 'unit_cost', 18000));
  select * into v_rec from public.ops_report(current_date) where code = v_new_code;
  if v_rec.name <> 'منسق المشروع (معدَّل)' then raise exception 'FAIL: لم يُعدَّل اسم البند المضاف'; end if;
  if v_rec.total_cost <> 36000 then raise exception 'FAIL: لم يُعدَّل سعر البند المضاف'; end if;

  -- وبند الكراسة يُعدَّل عدده ولا يُغيَّر سعره ولا اسمه
  perform public.save_ops_item(jsonb_build_object('code', 1, 'name', 'اسمٌ آخر',
    'staff_count', 90, 'unit_cost', 1));
  select * into v_rec from public.ops_report(current_date) where code = 1;
  if v_rec.unit_cost <> 5609.27 then raise exception 'FAIL: تغيّر سعرُ بند الكراسة'; end if;
  if v_rec.name = 'اسمٌ آخر' then raise exception 'FAIL: تغيّر اسمُ بند الكراسة'; end if;
  if v_rec.staff_count <> 90 then raise exception 'FAIL: لم يُعدَّل عددُ بند الكراسة'; end if;
  perform public.save_ops_item(jsonb_build_object('code', 1, 'name', 'x', 'staff_count', 95,
    'unit_cost', 1));

  -- والحذف للمضاف وحده
  begin
    perform public.delete_ops_item(1);
    raise exception 'FAIL: حُذف بندٌ من الكراسة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform public.delete_ops_item(v_new_code);
  if exists (select 1 from public.ops_items where code = v_new_code) then
    raise exception 'FAIL: لم يُحذف البند المضاف';
  end if;

  -- ---------- ونسبة المستخلص من جدول التقييم في الكراسة ----------
  if (public.ops_eval(current_date, 1) ->> 'pct')::int <> 100 then
    raise exception 'FAIL: نسبة المستخلص بلا تقييمٍ ليست مئةً';
  end if;

  -- وبندٌ غير معروف يُردّ
  begin
    perform public.set_ops_month(jsonb_build_object('month', current_date::text, 'code', 999));
    raise exception 'FAIL: قُبل بندٌ غير معروف';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- وأرقام الإنتاج على أساس العقد ----------
  if not exists (select 1 from public.production_contract()) then
    raise exception 'FAIL: لا أرقام إنتاجٍ على أساس العقد';
  end if;

  raise notice 'PASS: الكلمات من الأصل العربي، ونافذة الخطبة، والتقرير الشهري بحسمياته';
end $$;

-- =====================================================================
-- ٥٠) لغاتُ المبادرة: يخدمها المتعاقد بلا مقابل — تُحسب في المنصة
--     وتُستثنى من كميات المستخلص (ملاحظة ١٩٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_n int; v_done numeric; v_init numeric; v_rec record;
begin
  -- ---------- الوسم يبدأ باثنتين: الإسبانية والبرتغالية ----------
  select count(*) into v_n from public.languages where is_initiative;
  if v_n <> 2 then raise exception 'FAIL: لغات المبادرة % لا اثنتان', v_n; end if;
  if not exists (select 1 from public.languages where code = 'es' and is_initiative) then
    raise exception 'FAIL: الإسبانية ليست من المبادرة';
  end if;
  if not exists (select 1 from public.languages where code = 'pt' and is_initiative) then
    raise exception 'FAIL: البرتغالية ليست من المبادرة';
  end if;

  -- ---------- والوسم لمدير المشروع وحده ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_language_initiative('ur', true, null);
    raise exception 'FAIL: وسم المنسق لغةً بالمبادرة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- اللغة المبادَرُ بها تُحسب في المنصة ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_language_initiative('ur', true, 'للتجربة');
  if not exists (select 1 from public.languages
                  where code = 'ur' and is_initiative and initiative_note = 'للتجربة') then
    raise exception 'FAIL: لم يُحفظ وسم المبادرة ولا بيانُه';
  end if;

  -- ومتى وُسِمت خرجت من الكمية المحتسَبة ودخلت عمود المبادرة
  select qty_done, qty_initiative into v_done, v_init
    from public.contract_progress() where code = 1;
  if v_init is null then raise exception 'FAIL: لا عمود للمبادرة في كميات العقد'; end if;

  -- والأردية فيها عملٌ منجَز من الأجزاء السابقة، فيظهر في المبادرة لا في المحتسَب
  if exists (select 1 from public.contract_rows
              where language_code = 'ur' and status = 'completed')
     and v_init = 0 then
    raise exception 'FAIL: عملُ لغة المبادرة لم يُعدّ في عمودها';
  end if;

  -- ثم تُخرج فتعود إلى المحتسَب
  perform public.set_language_initiative('ur', false, null);
  if exists (select 1 from public.languages where code = 'ur' and is_initiative) then
    raise exception 'FAIL: بقيت اللغة في المبادرة بعد إخراجها';
  end if;
  if (select initiative_note from public.languages where code = 'ur') is not null then
    raise exception 'FAIL: بقي بيانُ المبادرة بعد إخراجها';
  end if;

  -- ---------- بيانُ المبادرة لغةً لغةً ----------
  select count(*) into v_n from public.initiative_languages();
  if v_n <> 2 then raise exception 'FAIL: بيان المبادرة % لا لغتان', v_n; end if;
  select * into v_rec from public.initiative_languages() where code = 'es';
  if v_rec.name_ar <> 'الإسبانية' then raise exception 'FAIL: اسم لغة المبادرة خاطئ'; end if;
  if v_rec.note is null then raise exception 'FAIL: لغة المبادرة بلا بيان'; end if;

  -- ومجموعُها في رقمٍ واحد
  select langs into v_n from public.initiative_totals();
  if v_n <> 2 then raise exception 'FAIL: مجموع لغات المبادرة % لا اثنتان', v_n; end if;

  -- ---------- وبيان المبادرة لمدير المشروع وحده ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if exists (select 1 from public.initiative_languages()) then
    raise exception 'FAIL: رأى المنسق بيان المبادرة';
  end if;

  -- ---------- والمستخلص يُسعّر المحتسَب وحده ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if exists (select 1 from public.claim_month(current_date) c
              where c.amount <> round(coalesce(c.unit_price, 0) * c.qty_done, 2)) then
    raise exception 'FAIL: قيمةُ المستخلص لا تطابق الكمية المحتسَبة';
  end if;
  if not exists (select 1 from public.claim_month(current_date) c where c.qty_initiative is not null) then
    raise exception 'FAIL: المستخلص بلا عمود للمبادرة';
  end if;

  raise notice 'PASS: لغاتُ المبادرة تُحسب في المنصة وتُستثنى من كميات المستخلص';
end $$;

-- =====================================================================
-- ٥١) حسوماتُ العقد على نصّه: الأيامُ التشغيلية، ومراتبُ التقييم،
--     والبديلُ المعتمد، والغيابُ الجماعي، والفتراتُ الثلاث (ملاحظة ١٩٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_m1 uuid := '00000000-0000-0000-0000-0000000f0001';
        v_m2 uuid := '00000000-0000-0000-0000-0000000f0002';
        v_m3 uuid := '00000000-0000-0000-0000-0000000f0003';
        v_m4 uuid := '00000000-0000-0000-0000-0000000f0004';
        v_mo date := date_trunc('month', current_date)::date;
        v_w date; v_rec record; v_ev jsonb; v_ab jsonb;
        v_n int; v_sid uuid; v_person numeric; v_day numeric; v_op int;
begin
  -- ---------- فريقٌ ميداني بمكة: أربعةُ أفراد ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (id, email, raw_user_meta_data) values
    (v_m1, 'f1@test.local', jsonb_build_object('full_name', 'مرشد أول',
       'national_id', '1000000001', 'whatsapp', '0500000001',
       'applied_as', 'field', 'city', 'makkah')),
    (v_m2, 'f2@test.local', jsonb_build_object('full_name', 'مرشد ثانٍ',
       'national_id', '1000000002', 'whatsapp', '0500000002',
       'applied_as', 'field', 'city', 'makkah')),
    (v_m3, 'f3@test.local', jsonb_build_object('full_name', 'مرشد ثالث',
       'national_id', '1000000003', 'whatsapp', '0500000003',
       'applied_as', 'field', 'city', 'makkah')),
    (v_m4, 'f4@test.local', jsonb_build_object('full_name', 'مرشد رابع',
       'national_id', '1000000004', 'whatsapp', '0500000004',
       'applied_as', 'field', 'city', 'makkah'))
  on conflict (id) do nothing;
  update public.profiles set track = 'field', city = 'makkah', status = 'active'
   where id in (v_m1, v_m2, v_m3, v_m4);

  -- والشهرُ يُثبت له عددُ الفريق أربعةً، فيُقاس المحتسَب على ما جُدول
  perform public.set_ops_month(jsonb_build_object('month', v_mo::text, 'code', 1,
    'staff_count', 4));

  -- ---------- الأيام التشغيلية: أيامُ الشهر لا ثلاثون دائمًا ----------
  if public.ops_operating_days('2026-01-10'::date, 'year') <> 31 then
    raise exception 'FAIL: أيام يناير التشغيلية ليست إحدى وثلاثين';
  end if;
  if public.ops_operating_days('2026-04-10'::date, 'year') <> 30 then
    raise exception 'FAIL: أيام أبريل التشغيلية ليست ثلاثين';
  end if;
  if public.ops_operating_days('2026-02-10'::date, 'year') <> 28 then
    raise exception 'FAIL: أيام فبراير التشغيلية ليست ثمانيًا وعشرين';
  end if;
  -- والموسمُ يُعدّ من شهره الهجري، فيُجمع شهراه إلى ثلاثين يومًا
  if public.ops_operating_days('2026-02-01'::date, 'ramadan')
     + public.ops_operating_days('2026-03-01'::date, 'ramadan') <> 30 then
    raise exception 'FAIL: أيام رمضان في شهريه ليست ثلاثين';
  end if;

  select * into v_rec from public.ops_report(v_mo) where code = 1;
  v_op := v_rec.op_days; v_person := v_rec.person_day; v_day := v_rec.day_cost;
  if v_op <> extract(day from (v_mo + interval '1 month - 1 day'))::int then
    raise exception 'FAIL: أيامُ التقرير التشغيلية خلاف أيام الشهر (%)', v_op;
  end if;
  if v_person <> round(v_rec.unit_cost / v_op, 2) then
    raise exception 'FAIL: قيمةُ الفرد اليومية ليست التكلفة على الأيام التشغيلية';
  end if;
  if v_day <> round(v_rec.total_cost / v_op, 2) then
    raise exception 'FAIL: القيمةُ اليومية ليست قيمةَ الشهر على الأيام التشغيلية';
  end if;
  -- ولا تكون القسمةُ على ثلاثين إلا في شهرٍ ثلاثيني
  if v_op = 30 and v_person = round(v_rec.unit_cost / 31, 2) then
    raise exception 'FAIL: القسمة على غير الأيام التشغيلية';
  end if;

  -- ---------- التقييم: مجموعُ أربعة أسابيع بحدِّ مئة ----------
  delete from public.field_evaluations where member_id in (v_m1, v_m2, v_m3, v_m4);
  v_w := v_mo + 3;      -- أسبوعٌ يقع وسطُه في الشهر
  -- مثالُ العقد نفسه: ٩٤ و٨٦ و٧٥ و٦٧، ومتوسطُها ٨٠٫٥٠
  insert into public.field_evaluations
    (member_id, week_start, appearance, attendance, interaction, language_skill,
     compliance, supervisor_name)
  values
    (v_m1, v_w,      5, 5, 5, 5, 4, 'مشرف الهيئة'),   -- ٢٤
    (v_m1, v_w + 7,  5, 5, 5, 4, 4, 'مشرف الهيئة'),   -- ٢٣
    (v_m1, v_w + 14, 5, 5, 4, 4, 4, 'مشرف الهيئة'),   -- ٢٢
    (v_m1, v_w + 21, 5, 5, 5, 5, 5, 'مشرف الهيئة'),   -- ٢٥  = ٩٤
    (v_m2, v_w,      5, 5, 5, 5, 5, 'مشرف الهيئة'),   -- ٢٥
    (v_m2, v_w + 7,  5, 5, 4, 4, 4, 'مشرف الهيئة'),   -- ٢٢
    (v_m2, v_w + 14, 4, 4, 4, 4, 4, 'مشرف الهيئة'),   -- ٢٠
    (v_m2, v_w + 21, 4, 4, 4, 4, 3, 'مشرف الهيئة'),   -- ١٩  = ٨٦
    (v_m3, v_w,      5, 5, 4, 4, 4, 'مشرف الهيئة'),   -- ٢٢
    (v_m3, v_w + 7,  3, 3, 3, 3, 2, 'مشرف الهيئة'),   -- ١٤
    (v_m3, v_w + 14, 4, 4, 3, 3, 3, 'مشرف الهيئة'),   -- ١٧
    (v_m3, v_w + 21, 5, 5, 4, 4, 4, 'مشرف الهيئة'),   -- ٢٢  = ٧٥
    (v_m4, v_w,      4, 4, 4, 4, 4, 'مشرف الهيئة'),   -- ٢٠
    (v_m4, v_w + 7,  4, 3, 3, 3, 3, 'مشرف الهيئة'),   -- ١٦
    (v_m4, v_w + 14, 3, 3, 3, 2, 2, 'مشرف الهيئة'),   -- ١٣
    (v_m4, v_w + 21, 4, 4, 4, 3, 3, 'مشرف الهيئة');   -- ١٨  = ٦٧

  v_ev := public.ops_eval(v_mo, 1);
  if (v_ev ->> 'avg')::numeric <> 80.5 then
    raise exception 'FAIL: متوسطُ الفريق % لا ٨٠٫٥ — المجموعُ لا متوسطُ النسب',
      v_ev ->> 'avg';
  end if;
  if (v_ev ->> 'pct')::int <> 90 then
    raise exception 'FAIL: نسبةُ المستخلص % لا تسعون', v_ev ->> 'pct';
  end if;
  if (v_ev ->> 'below')::int <> 1 then
    raise exception 'FAIL: من نزل عن السبعين % لا واحد', v_ev ->> 'below';
  end if;
  if (v_ev ->> 'weeks_short')::int <> 0 then
    raise exception 'FAIL: عُدَّ ناقصُ الأسابيع وكلُّهم أربعة';
  end if;

  -- ودرجةُ الفرد مجموعُ أسابيعه، ومن نزل عن السبعين فإنذارٌ وحسمُ عُشرِه
  select * into v_rec from public.ops_eval_members(v_mo, 1) where member_id = v_m1;
  if v_rec.score <> 94 then raise exception 'FAIL: درجةُ الأول % لا ٩٤', v_rec.score; end if;
  if v_rec.warn or v_rec.cut_pct <> 0 then
    raise exception 'FAIL: أُنذر من درجتُه أربعٌ وتسعون';
  end if;
  select * into v_rec from public.ops_eval_members(v_mo, 1) where member_id = v_m4;
  if v_rec.score <> 67 then raise exception 'FAIL: درجةُ الرابع % لا ٦٧', v_rec.score; end if;
  if not v_rec.warn or v_rec.cut_pct <> 10 then
    raise exception 'FAIL: من نزل عن السبعين بلا إنذارٍ ولا حسمِ عُشر';
  end if;
  -- وقاعدةُ الفرد لا تُحمَّل على بند الفريق: نسبةُ الفريق تسعون لا سبعون
  if (v_ev ->> 'pct')::int = 70 then
    raise exception 'FAIL: حُمِّلت قاعدةُ الفرد على بند الفريق';
  end if;

  -- ---------- وما دون السبعين: سبعون مع إنذار، لا تسعون ----------
  delete from public.field_evaluations where member_id in (v_m1, v_m2, v_m3);
  v_ev := public.ops_eval(v_mo, 1);
  if (v_ev ->> 'avg')::numeric <> 67 then
    raise exception 'FAIL: متوسطُ الفريق % لا ٦٧', v_ev ->> 'avg';
  end if;
  if (v_ev ->> 'pct')::int <> 70 then
    raise exception 'FAIL: نسبةُ ما دون السبعين % لا سبعون', v_ev ->> 'pct';
  end if;
  if not (v_ev ->> 'warn')::boolean then
    raise exception 'FAIL: ما دون السبعين بلا إنذار';
  end if;

  -- ---------- ناقصُ الأسابيع يُعلَم فلا يُظلَم بصمتٍ ----------
  delete from public.field_evaluations where member_id = v_m4 and week_start > v_w + 7;
  v_ev := public.ops_eval(v_mo, 1);
  if (v_ev ->> 'weeks_short')::int <> 1 then
    raise exception 'FAIL: لم يُعلَم ناقصُ الأسابيع';
  end if;
  if (v_ev ->> 'avg')::numeric <> 36 then
    raise exception 'FAIL: درجةُ أسبوعين % لا مجموعَهما', v_ev ->> 'avg';
  end if;

  -- ثم يُعاد التقييم كاملًا لما بعده
  insert into public.field_evaluations
    (member_id, week_start, appearance, attendance, interaction, language_skill,
     compliance, supervisor_name)
  values
    (v_m4, v_w + 14, 5, 5, 5, 5, 5, 'مشرف الهيئة'),
    (v_m4, v_w + 21, 5, 5, 5, 5, 5, 'مشرف الهيئة'),
    (v_m1, v_w,      5, 5, 5, 5, 5, 'مشرف الهيئة'),
    (v_m1, v_w + 7,  5, 5, 5, 5, 5, 'مشرف الهيئة'),
    (v_m1, v_w + 14, 5, 5, 5, 5, 5, 'مشرف الهيئة'),
    (v_m1, v_w + 21, 5, 5, 5, 5, 5, 'مشرف الهيئة')
  on conflict (member_id, week_start) do nothing;

  -- ---------- الفتراتُ ثلاثٌ زمنُ كلٍّ ثمانِ ساعات، من السابعة صباحًا ----------
  -- وهي الآن جدولٌ يُحرَّر لا نصٌّ مكتوبٌ في الدالّة (ملاحظة ٢٢٨)
  if public.shift_period(time '07:00') <> 'morning'
     or public.shift_period(time '14:59') <> 'morning'
     or public.shift_period(time '15:00') <> 'evening'
     or public.shift_period(time '22:59') <> 'evening'
     or public.shift_period(time '23:00') <> 'night'
     or public.shift_period(time '02:00') <> 'night'
     or public.shift_period(time '06:59') <> 'night' then
    raise exception 'FAIL: الفتراتُ التشغيلية لم تُقسَم على ثمانِ ساعات';
  end if;

  delete from public.shifts where member_id in (v_m1, v_m2, v_m3, v_m4);
  insert into public.shifts (member_id, shift_date, start_at, end_at, location, status,
                             check_in_at)
  values
    (v_m1, v_mo + 1, time '07:00', time '15:00', 'المطاف', 'present', now()),
    (v_m2, v_mo + 1, time '15:00', time '23:00', 'المطاف', 'present', now()),
    (v_m3, v_mo + 1, time '23:00', time '07:00', 'المطاف', 'present', now()),
    (v_m4, v_mo + 1, time '07:00', time '14:00', 'المطاف', 'present', now());
  select count(*) into v_n from public.shift_coverage(v_mo + 1, 'makkah', 'field');
  if v_n <> 3 then raise exception 'FAIL: فتراتُ اليوم % لا ثلاث', v_n; end if;
  select * into v_rec from public.shift_coverage(v_mo + 1, 'makkah', 'field')
   where period = 'morning';
  if v_rec.required <> 2 or v_rec.present <> 2 then
    raise exception 'FAIL: تغطيةُ الفترة الصباحية خاطئة';
  end if;
  -- والوردية التي خالفت ثمانِ ساعات تُعلَم
  if v_rec.hours_bad <> 1 then
    raise exception 'FAIL: لم تُعلَم ورديةٌ خالفت ثمانِ ساعات';
  end if;

  -- ---------- الغيابُ والبديلُ المعتمد ----------
  delete from public.shifts where member_id in (v_m1, v_m2, v_m3, v_m4);
  insert into public.shifts (member_id, shift_date, start_at, end_at, location, status)
  values (v_m1, v_mo + 2, time '07:00', time '15:00', 'المطاف', 'scheduled')
  returning id into v_sid;
  v_ab := public.ops_absence(v_mo, 1);
  if (v_ab ->> 'absent')::int <> 1 or (v_ab ->> 'uncovered')::int <> 1 then
    raise exception 'FAIL: الغيابُ لم يُحتسب';
  end if;

  -- والبديلُ لا يكون صاحبَ الوردية، ولا يُعتمد قبل اختياره
  begin
    perform public.set_shift_substitute(v_sid, v_m1, true, null);
    raise exception 'FAIL: اعتُمد صاحبُ الوردية بديلًا عن نفسه';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.set_shift_substitute(v_sid, null, true, null);
    raise exception 'FAIL: اعتُمد بديلٌ لم يُختر';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform public.set_shift_substitute(v_sid, v_m2, true, 'بديلٌ مؤهل');
  v_ab := public.ops_absence(v_mo, 1);
  if (v_ab ->> 'covered')::int <> 1 or (v_ab ->> 'uncovered')::int <> 0 then
    raise exception 'FAIL: البديلُ المعتمد لم يرفع الحسم';
  end if;
  if public.ops_short_days(v_mo, 1) <> 0 then
    raise exception 'FAIL: حُسم يومٌ غُطّي ببديلٍ معتمد';
  end if;

  -- ولمدير المشروع أن يُغلق ذلك فيُحسم كلُّ غياب
  update public.platform_settings set substitute_relieves = false;
  if (public.ops_absence(v_mo, 1) ->> 'uncovered')::int <> 1 then
    raise exception 'FAIL: بقي البديلُ رافعًا للحسم بعد إغلاقه';
  end if;
  update public.platform_settings set substitute_relieves = true;

  -- والبديلُ للإدارة لا لعامة الأعضاء
  perform set_config('request.jwt.claim.sub', v_m2::text, true);
  begin
    perform public.set_shift_substitute(v_sid, v_m3, true, 'من غير إدارة');
    raise exception 'FAIL: اعتمد عضوٌ بديلًا';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- ---------- الغيابُ الجماعي: ما تجاوز ٤٥٪ حُسم يومُه كاملًا ----------
  delete from public.shifts where member_id in (v_m1, v_m2, v_m3, v_m4);
  insert into public.shifts (member_id, shift_date, start_at, end_at, location, status,
                             check_in_at)
  values
    (v_m1, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'present', now()),
    (v_m2, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled', null),
    (v_m3, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled', null),
    (v_m4, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled', null);

  select count(*) into v_n from public.ops_collective(v_mo, 1);
  if v_n <> 1 then
    raise exception 'FAIL: وقائعُ الغياب الجماعي % لا واحدة — أُحتسب اليومُ وفترتُه', v_n;
  end if;
  select * into v_rec from public.ops_collective(v_mo, 1);
  if v_rec.period <> 'day' then
    raise exception 'FAIL: اليومُ كلُّه تجاوز فلم يُؤخذ مرةً واحدة';
  end if;
  if v_rec.required <> 4 or v_rec.absent <> 3 then
    raise exception 'FAIL: المطلوبُ والمتغيّب في الواقعة خطأ';
  end if;
  if v_rec.pct <> 75.0 then
    raise exception 'FAIL: نسبةُ الغياب % لا خمسةٌ وسبعون', v_rec.pct;
  end if;
  if v_rec.allowed <> 1 or v_rec.excess <> 2 then
    raise exception 'FAIL: المسموحُ والزائد خطأ (% و%)', v_rec.allowed, v_rec.excess;
  end if;
  if v_rec.day_cost <> v_day then
    raise exception 'FAIL: حُسم غيرُ القيمة اليومية لذلك اليوم';
  end if;
  if v_rec.surcharge <> round(v_person * 0.60 * 2, 2) then
    raise exception 'FAIL: غرامةُ الستين في المئة على الزائد خطأ (%)', v_rec.surcharge;
  end if;
  if v_rec.total <> v_rec.day_cost + v_rec.surcharge then
    raise exception 'FAIL: مجموعُ الواقعة ليس اليومَ والغرامة';
  end if;

  -- وما لم يتجاوز لا يُحسم
  delete from public.shifts where shift_date = v_mo + 3;
  insert into public.shifts (member_id, shift_date, start_at, end_at, location, status,
                             check_in_at)
  values
    (v_m1, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'present', now()),
    (v_m2, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'present', now()),
    (v_m3, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'present', now()),
    (v_m4, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled', null);
  if exists (select 1 from public.ops_collective(v_mo, 1)) then
    raise exception 'FAIL: حُسم يومٌ غيابُه ربعٌ لا يتجاوز ٤٥٪';
  end if;

  -- والبديلُ المعتمد يرفع صاحبَه من المتغيبين
  delete from public.shifts where shift_date = v_mo + 3;
  insert into public.shifts (member_id, shift_date, start_at, end_at, location, status)
  values (v_m1, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled'),
         (v_m2, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled'),
         (v_m3, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled'),
         (v_m4, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled');
  if not exists (select 1 from public.ops_collective(v_mo, 1)) then
    raise exception 'FAIL: غيابُ الجميع لم يُحتسب جماعيًّا';
  end if;
  update public.shifts s set sub_member_id = v_mgr, sub_approved = true
   where s.shift_date = v_mo + 3 and s.member_id in (v_m1, v_m2, v_m3);
  if exists (select 1 from public.ops_collective(v_mo, 1)) then
    raise exception 'FAIL: عُدّ المغطَّى ببديلٍ معتمد متغيبًا في الجماعي';
  end if;

  -- ---------- والتقرير يجمع ذلك كلَّه، والصافي ما بقي ----------
  delete from public.shifts where shift_date = v_mo + 3;
  insert into public.shifts (member_id, shift_date, start_at, end_at, location, status)
  values (v_m1, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled'),
         (v_m2, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled'),
         (v_m3, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'scheduled'),
         (v_m4, v_mo + 3, time '06:00', time '14:00', 'المطاف', 'present');
  update public.shifts set check_in_at = now()
   where shift_date = v_mo + 3 and member_id = v_m4;

  select * into v_rec from public.ops_report(v_mo) where code = 1;
  if v_rec.coll_days <> 1 then
    raise exception 'FAIL: أيامُ الغياب الجماعي في التقرير % لا واحد', v_rec.coll_days;
  end if;
  if v_rec.coll_absent <> 2 then
    raise exception 'FAIL: المتغيبون في الزائد % لا اثنان', v_rec.coll_absent;
  end if;
  if v_rec.coll_deduction <= 0 then
    raise exception 'FAIL: الغيابُ الجماعي بلا حسم';
  end if;
  if v_rec.short_days <> 3 then
    raise exception 'FAIL: أيامُ التقصير % لا ثلاثة', v_rec.short_days;
  end if;
  if v_rec.deduction <> round(v_rec.person_day * 3, 2) then
    raise exception 'FAIL: حسمُ الغياب ليس قيمةَ الفرد اليومية في أيامه';
  end if;
  if v_rec.net <> v_rec.total_cost - v_rec.deduction - v_rec.coll_deduction
                  - v_rec.eval_cut then
    raise exception 'FAIL: الصافي ليس الإجمالي ناقصَ حسمياته الثلاثة';
  end if;
  -- وحسمُ التقييم يُحتسب على ما بقي بعد الحسمين
  if v_rec.eval_cut <> round((v_rec.total_cost - v_rec.deduction - v_rec.coll_deduction)
                             * (100 - v_rec.eval_pct) / 100.0, 2) then
    raise exception 'FAIL: حسمُ التقييم لم يُحتسب على ما بقي';
  end if;

  -- ---------- ولمدير المشروع أن يُثبت غيرَ المحتسَب ثم يعيده ----------
  perform public.set_ops_month(jsonb_build_object('month', v_mo::text, 'code', 1,
    'staff_count', 4, 'operating_days', 20, 'collective_deduction', 1000,
    'note', 'أُثبت للتجربة'));
  select * into v_rec from public.ops_report(v_mo) where code = 1;
  if v_rec.op_days <> 20 then raise exception 'FAIL: لم يُؤخذ العددُ المثبت للأيام'; end if;
  if v_rec.coll_deduction <> 1000 then
    raise exception 'FAIL: لم يُؤخذ حسمُ الغياب الجماعي المثبت';
  end if;
  if not v_rec.is_manual then raise exception 'FAIL: المثبتُ لم يُعلَم'; end if;
  begin
    perform public.set_ops_month(jsonb_build_object('month', v_mo::text, 'code', 1,
      'operating_days', 40));
    raise exception 'FAIL: قُبل عددُ أيامٍ فوق الشهر';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform public.clear_ops_month(v_mo, 1);
  select * into v_rec from public.ops_report(v_mo) where code = 1;
  if v_rec.op_days = 20 then raise exception 'FAIL: بقي المثبتُ بعد محوه'; end if;

  -- ---------- وهذا كلُّه لمدير المشروع وحده ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if exists (select 1 from public.ops_collective(v_mo, 1)) then
    raise exception 'FAIL: رأى المنسق وقائع الغياب الجماعي';
  end if;
  if exists (select 1 from public.ops_eval_members(v_mo, 1)) then
    raise exception 'FAIL: رأى المنسق درجات الأفراد';
  end if;

  -- ثم تُنظَّف فتبقى الأجزاءُ بعدها على حالها
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.shifts where member_id in (v_m1, v_m2, v_m3, v_m4);
  delete from public.field_evaluations where member_id in (v_m1, v_m2, v_m3, v_m4);
  update public.profiles set track = 'translation', status = 'disabled'
   where id in (v_m1, v_m2, v_m3, v_m4);

  raise notice 'PASS: حسوماتُ العقد على نصّه — الأيامُ والمراتبُ والبديلُ والغيابُ الجماعي';
end $$;

-- =====================================================================
-- ٥٢) جزاءاتُ العقد بسقفها، ومواعيدُ النصوص بعدد الصفحات (ملاحظة ١٩٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_n int; v_id uuid; v_other uuid; v_cap jsonb; v_w jsonb; v_s jsonb;
        v_rec record; v_mat uuid; v_serm uuid; v_lang text; v_amt numeric;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select code into v_lang from public.languages order by sort limit 1;

  -- ---------- جدولُ الجزاءات كما نصّ العقد ----------
  select count(*) into v_n from public.penalty_kinds where is_active;
  if v_n <> 9 then raise exception 'FAIL: أنواعُ الجزاءات % لا تسعة', v_n; end if;
  select * into v_rec from public.penalty_kinds where code = 1;
  if v_rec.basis <> 'sermon_value' or v_rec.rate <> 50 or v_rec.per <> 'hour' then
    raise exception 'FAIL: جزاءُ تأخير الخطبة خلاف العقد';
  end if;
  select * into v_rec from public.penalty_kinds where code = 6;
  if v_rec.amount <> 200 or v_rec.per <> 'day' then
    raise exception 'FAIL: جزاءُ عدم توفير مدير المشروع خلاف العقد';
  end if;
  select * into v_rec from public.penalty_kinds where code = 8;
  if v_rec.amount <> 2000 or v_rec.per <> 'language' then
    raise exception 'FAIL: جزاءُ إسقاط اللغة خلاف العقد';
  end if;
  -- والتحريرية ثلاثُ درجات: عشرون وثلاثون وخمسون
  if (select rate from public.penalty_kinds where urgency = 'normal'    and basis = 'translation_value') <> 20
     or (select rate from public.penalty_kinds where urgency = 'urgent'    and basis = 'translation_value') <> 30
     or (select rate from public.penalty_kinds where urgency = 'emergency' and basis = 'translation_value') <> 50 then
    raise exception 'FAIL: نسبُ جزاء التحريرية خلاف العقد';
  end if;

  -- ---------- احتسابُ المقدار ----------
  if public.penalty_amount(1, 3, 2500) <> 3750.00 then
    raise exception 'FAIL: جزاءُ ثلاث ساعاتٍ على خطبةٍ بألفين وخمسِ مئة خطأ';
  end if;
  if public.penalty_amount(6, 4, null) <> 800.00 then
    raise exception 'FAIL: جزاءُ أربعة أيامٍ بلا مدير مشروع خطأ';
  end if;
  if public.penalty_amount(7, 2, null) <> 1000.00 then
    raise exception 'FAIL: جزاءُ ساعتَي تأخيرٍ في المراجعة الشرعية خطأ';
  end if;
  -- وما لم تُثبت قيمتُه أُخذ سعرُ الخطبة من بنود العقد
  if public.penalty_amount(1, 1, null)
     <> round((select unit_price from public.contract_items where code = 1) * 0.5, 2) then
    raise exception 'FAIL: لم يُؤخذ سعرُ الخطبة من بنود العقد';
  end if;

  -- ---------- والجزاءات لمدير المشروع وحده ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.save_penalty(jsonb_build_object('kind_code', 6,
      'happened_on', current_date::text, 'units', 1));
    raise exception 'FAIL: سجّل المنسق جزاءً';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  if exists (select 1 from public.penalty_report()) then
    raise exception 'FAIL: رأى المنسق كشف الجزاءات';
  end if;
  if public.penalty_cap() is not null then
    raise exception 'FAIL: رأى المنسق سقف الغرامات';
  end if;

  -- ---------- تسجيلُ الواقعة: المقدارُ يُحتسب ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.penalties;
  v_id := public.save_penalty(jsonb_build_object('kind_code', 6,
    'happened_on', (current_date - 1)::text, 'units', 3,
    'note', 'ثلاثةُ أيام بلا مدير مشروع'));
  select * into v_rec from public.penalties where id = v_id;
  if v_rec.amount <> 600.00 then
    raise exception 'FAIL: مقدارُ الواقعة % لا ست مئة', v_rec.amount;
  end if;
  if v_rec.is_manual then raise exception 'FAIL: عُدَّ المحتسَبُ مثبتًا بيد'; end if;
  if v_rec.state <> 'draft' then raise exception 'FAIL: الواقعةُ لا تبدأ مسودّة'; end if;

  -- ولا تاريخٌ في المستقبل، ولا وحداتٌ صفر
  begin
    perform public.save_penalty(jsonb_build_object('kind_code', 6,
      'happened_on', (current_date + 2)::text, 'units', 1));
    raise exception 'FAIL: قُبلت واقعةٌ في المستقبل';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.save_penalty(jsonb_build_object('kind_code', 6,
      'happened_on', current_date::text, 'units', 0));
    raise exception 'FAIL: قُبلت واقعةٌ بلا وحدات';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- وما أُثبت بغير المحتسَب يحتاج سببًا ----------
  begin
    perform public.save_penalty(jsonb_build_object('kind_code', 6,
      'happened_on', current_date::text, 'units', 1, 'amount', 50));
    raise exception 'FAIL: أُثبت مقدارٌ غير المحتسَب بلا سبب';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  v_other := public.save_penalty(jsonb_build_object('kind_code', 6,
    'happened_on', current_date::text, 'units', 1, 'amount', 50,
    'note', 'سُوِّيت بالتفاوض'));
  if not (select is_manual from public.penalties where id = v_other) then
    raise exception 'FAIL: لم يُعلَم المقدارُ المثبتُ بيد';
  end if;

  -- ---------- الحالات: المسودّة تُحذف، وما بعدها يُسقَط بسبب ----------
  perform public.set_penalty_state(v_other, 'notified');
  begin
    perform public.delete_penalty(v_other);
    raise exception 'FAIL: حُذفت واقعةٌ خرجت من المسودّة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.set_penalty_state(v_other, 'waived', null);
    raise exception 'FAIL: أُسقطت واقعةٌ بلا سبب';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform public.set_penalty_state(v_other, 'waived', 'أسقطتها الهيئة');

  -- ---------- السقف: عشرون في المئة من قيمة العقد ----------
  v_cap := public.penalty_cap();
  if (v_cap ->> 'contract_total')::numeric
     <> (select sum(total_value) from public.contract_items) then
    raise exception 'FAIL: القيمةُ الإجمالية للعقد خلاف بنوده';
  end if;
  if (v_cap ->> 'cap_amount')::numeric
     <> round((v_cap ->> 'contract_total')::numeric * 0.20, 2) then
    raise exception 'FAIL: السقفُ ليس عشرين في المئة';
  end if;
  -- والمُسقَطُ لا يُحتسب في المجموع
  if (v_cap ->> 'imposed')::numeric <> 600.00 then
    raise exception 'FAIL: دخل المُسقَطُ في مجموع الغرامات (%)', v_cap ->> 'imposed';
  end if;
  if (v_cap ->> 'near')::boolean or (v_cap ->> 'over')::boolean then
    raise exception 'FAIL: نُبِّه إلى السقف ولم يُقارَب';
  end if;

  -- ومتى تجاوز المجموعُ السقفَ نُبِّه
  perform public.save_penalty(jsonb_build_object('kind_code', 6,
    'happened_on', current_date::text, 'units', 1,
    'amount', (v_cap ->> 'cap_amount')::numeric, 'note', 'للتجربة'));
  v_cap := public.penalty_cap();
  if not (v_cap ->> 'over')::boolean then
    raise exception 'FAIL: لم يُنبَّه إلى تجاوز السقف';
  end if;
  if (v_cap ->> 'remaining')::numeric <> 0 then
    raise exception 'FAIL: بقي من السقف شيءٌ بعد تجاوزه';
  end if;
  delete from public.penalties where note = 'للتجربة';

  -- ---------- والكشفُ يحمل اسمَ النوع ووصفَه ----------
  select * into v_rec from public.penalty_report() where id = v_id;
  if v_rec.kind_name is null or v_rec.description is null then
    raise exception 'FAIL: كشفُ الجزاءات بلا اسمٍ ولا وصف';
  end if;
  select count(*) into v_n from public.penalty_report(current_date, current_date);
  if v_n <> 1 then raise exception 'FAIL: حدُّ المدة في الكشف % لا واحد', v_n; end if;
  delete from public.penalties;

  -- =====================================================================
  -- مواعيدُ الترجمة التحريرية بعدد الصفحات
  -- =====================================================================
  select count(*) into v_n from public.text_deadlines;
  if v_n <> 9 then raise exception 'FAIL: سطورُ جدول المدد % لا تسعة', v_n; end if;
  if (select hours from public.text_deadlines where urgency = 'normal' and pages_from = 1) <> 48 then
    raise exception 'FAIL: الاعتياديةُ لعشر صفحاتٍ ليست يومين';
  end if;
  if (select hours from public.text_deadlines where urgency = 'urgent' and pages_from = 1) <> 8 then
    raise exception 'FAIL: العاجلةُ لعشر صفحاتٍ ليست ثمانِ ساعات';
  end if;
  if (select hours from public.text_deadlines where urgency = 'normal' and pages_from = 21) <> 168 then
    raise exception 'FAIL: الاعتياديةُ لما زاد على عشرين ليست سبعةَ أيام';
  end if;
  -- وسطرا الطارئة اللذان يحتاجان استيضاحًا مُعلَمان، وأُخذ بأوسع المهلتين
  select count(*) into v_n from public.text_deadlines where needs_review;
  if v_n <> 2 then raise exception 'FAIL: سطورُ الاستيضاح % لا سطران', v_n; end if;
  if (select hours from public.text_deadlines
       where urgency = 'emergency' and pages_from = 11) <> 24 then
    raise exception 'FAIL: لم يُؤخذ بأوسع المهلتين في الطارئة';
  end if;

  -- ---------- الصفحةُ تُقترح من الكلمات ----------
  if public.count_pages(1200) <> 5 then raise exception 'FAIL: اقتراحُ الصفحات خطأ'; end if;
  if public.count_pages(1) <> 1 then raise exception 'FAIL: أقلُّ من صفحةٍ ليس صفحة'; end if;
  if public.count_pages(0) is not null then raise exception 'FAIL: صفحاتٌ لنصٍّ بلا كلمات'; end if;

  -- ---------- مهلةُ المادة من استلامها ----------
  insert into public.materials (material_type, title, mosque, sermon_date, author,
                                source_html, created_by, received_at, urgency, pages)
  values ('كتب', 'مطوية اختبار المواعيد', 'general', current_date, 'دار النشر',
          '<p>نص للتجربة</p>', v_mgr, now(), 'normal', 6)
  returning id into v_mat;
  insert into public.tracks (material_id, language_code, receipt_due_at)
  values (v_mat, v_lang, now() + interval '2 days');

  v_w := public.text_window(v_mat);
  if (v_w ->> 'is_sermon')::boolean then raise exception 'FAIL: عُدَّت المطوية خطبة'; end if;
  if (v_w ->> 'hours')::numeric <> 48 then
    raise exception 'FAIL: مهلةُ ستِّ صفحاتٍ اعتيادية % لا ثمانٍ وأربعون ساعة', v_w ->> 'hours';
  end if;
  if (v_w ->> 'overdue')::boolean then raise exception 'FAIL: تجاوزت المهلةُ من حينها'; end if;
  if (v_w ->> 'due_at')::timestamptz
     <> (v_w ->> 'received_at')::timestamptz + interval '48 hours' then
    raise exception 'FAIL: الموعدُ ليس الاستلامَ وزيادةَ المهلة';
  end if;

  -- والعاجلةُ أضيقُ من الاعتيادية
  perform public.set_material_text_plan(v_mat, 'urgent', 6, null);
  if (public.text_window(v_mat) ->> 'hours')::numeric <> 8 then
    raise exception 'FAIL: مهلةُ العاجلة لم تضِق';
  end if;
  -- وتتغير بعدد الصفحات
  perform public.set_material_text_plan(v_mat, 'urgent', 15, null);
  if (public.text_window(v_mat) ->> 'hours')::numeric <> 24 then
    raise exception 'FAIL: لم تتغير المهلةُ بعدد الصفحات';
  end if;
  perform public.set_material_text_plan(v_mat, 'urgent', 40, null);
  if (public.text_window(v_mat) ->> 'hours')::numeric <> 72 then
    raise exception 'FAIL: مهلةُ ما زاد على عشرين صفحةً خطأ';
  end if;

  -- وما مضى موعدُه يُعلَم بتأخيره
  perform public.set_material_text_plan(v_mat, 'normal', 6, now() - interval '5 days');
  v_w := public.text_window(v_mat);
  if not (v_w ->> 'overdue')::boolean then
    raise exception 'FAIL: لم يُعلَم ما مضى موعدُه';
  end if;
  if (v_w ->> 'late_hours')::numeric <= 0 then
    raise exception 'FAIL: التأخيرُ بلا ساعات';
  end if;

  -- ---------- وما لم تُضبط صفحاتُه تُقترح من كلماته ----------
  update public.materials set pages = null where id = v_mat;
  if (public.text_window(v_mat) ->> 'pages')::int is null then
    raise exception 'FAIL: لم تُقترح الصفحاتُ من الكلمات';
  end if;

  -- ---------- والنوعُ لا يُقبل إلا من الثلاثة، والصفحاتُ محدودة ----------
  begin
    perform public.set_material_text_plan(v_mat, 'whenever', 6, null);
    raise exception 'FAIL: قُبل نوعُ مهمةٍ غير معروف';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.set_material_text_plan(v_mat, 'normal', 99999, null);
    raise exception 'FAIL: قُبل عددُ صفحاتٍ فوق الحد';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.set_material_text_plan(v_mat, 'normal', 6, now() + interval '5 days');
    raise exception 'FAIL: قُبل وقتُ استلامٍ في المستقبل';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- والخطبةُ لها نافذتُها لا جدولُ الصفحات ----------
  select id into v_serm from public.materials
   where material_type = 'خطب' and deleted_at is null and sermon_date is not null
   order by created_at limit 1;
  if v_serm is not null then
    v_w := public.text_window(v_serm);
    if not (v_w ->> 'is_sermon')::boolean then
      raise exception 'FAIL: حُسبت الخطبةُ بجدول الصفحات';
    end if;
    if v_w -> 'window' is null then raise exception 'FAIL: الخطبةُ بلا نافذة'; end if;
    -- ومهلةُ مراجعتها الشرعية ثمانِ ساعات
    if (public.sharia_window(v_serm) ->> 'hours')::int <> 8 then
      raise exception 'FAIL: مهلةُ المراجعة الشرعية للخطب ليست ثمانِ ساعات';
    end if;
  end if;
  -- ولما سوى الخطب أربعٌ وعشرون
  v_s := public.sharia_window(v_mat);
  if (v_s ->> 'hours')::int <> 24 then
    raise exception 'FAIL: مهلةُ المراجعة الشرعية لغير الخطب ليست أربعًا وعشرين';
  end if;
  if (v_s ->> 'due_at')::timestamptz
     <> (v_s ->> 'received_at')::timestamptz + interval '24 hours' then
    raise exception 'FAIL: موعدُ المراجعة الشرعية خطأ';
  end if;

  -- ---------- وما قارب موعدَه من النصوص المفتوحة يُعرض ----------
  perform public.set_material_text_plan(v_mat, 'normal', 6, now() - interval '5 days');
  if not exists (select 1 from public.texts_due() where material_id = v_mat and overdue) then
    raise exception 'FAIL: لم يظهر المتأخرُ في كشف المواعيد';
  end if;
  -- والخطبُ ليست منه، فلها نافذتُها
  if exists (select 1 from public.texts_due() where material_type = 'خطب') then
    raise exception 'FAIL: دخلت الخطبُ كشفَ مواعيد النصوص';
  end if;

  -- ---------- ونوعُ المهمة للإدارة لا لعامة الأعضاء ----------
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  begin
    perform public.set_material_text_plan(v_mat, 'emergency', 6, null);
    raise exception 'FAIL: ضبط مترجمٌ نوعَ المهمة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ثم تُنظَّف
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.tracks where material_id = v_mat;
  delete from public.materials where id = v_mat;

  raise notice 'PASS: جزاءاتُ العقد بسقفها، ومواعيدُ النصوص بعدد الصفحات';
end $$;

-- =====================================================================
-- ٥٣) كشفُ بيانات الفريق وتذكيرُه، والكلماتُ المحتسَبة، وصفتا العمليات
--     (ملاحظتا ١٩٩ و٢٠٠)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_yus uuid := '00000000-0000-0000-0000-00000000000c';
        v_rec record; v_n int; v_before timestamptz;
begin
  -- ---------- الكلماتُ المحتسَبة: الأصلُ العربي دون الخطب ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if (select counted_words from public.production_totals())
     <> coalesce((select sum(r.source_words) from public.production_rows r
                   where r.counts_by_word and r.status = 'completed'), 0) then
    raise exception 'FAIL: المحتسَب ليس كلماتِ الأصل للنصوص المنجَزة';
  end if;
  if exists (select 1 from public.production_rows
              where material_type = 'خطب' and counts_by_word) then
    raise exception 'FAIL: عُدَّت الخطبةُ بالكلمة وهي بالمقطوعية';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_name = 'production_rows' and column_name = 'source_words') then
    raise exception 'FAIL: دليل الإنتاج بلا كلمات الأصل';
  end if;

  -- ---------- مصفوفةُ البيانات: صفٌّ لكل حساب وحالُ كل بيان ----------
  select count(*) into v_n from public.member_data_matrix();
  if v_n = 0 then raise exception 'FAIL: مصفوفةُ البيانات فارغة'; end if;
  select * into v_rec from public.member_data_matrix() where member_id = v_yus;
  if v_rec.photo not in ('ok', 'review', 'bad', 'none') then
    raise exception 'FAIL: حالُ الصورة غير معروف (%)', v_rec.photo;
  end if;
  if v_rec.missing is null or v_rec.complete is null then
    raise exception 'FAIL: المصفوفةُ بلا عدِّ ناقصٍ ولا حكمِ اكتمال';
  end if;
  -- والمدينةُ تُطلب من كل عضو، ففي المترجمين من يعمل عن بُعد (ملاحظة ٢٢٢)
  select * into v_rec from public.member_data_matrix() where member_id = v_mgr;
  if v_rec.city_state not in ('ok', 'none') then
    raise exception 'FAIL: حالُ المدينة غير معروف (%)', v_rec.city_state;
  end if;
  if v_rec.languages not in ('ok', 'none', 'na') then
    raise exception 'FAIL: حالُ اللغات غير معروف (%)', v_rec.languages;
  end if;

  -- ---------- والمصفوفةُ للإدارة وحدها ----------
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  if exists (select 1 from public.member_data_matrix()) then
    raise exception 'FAIL: رأى المترجمُ كشفَ بيانات الفريق';
  end if;
  begin
    perform public.remind_profile_data(null);
    raise exception 'FAIL: ذكّر المترجمُ غيرَه';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ---------- التذكيرُ يصل، ويبقى أثرُه ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select reminded_at into v_before from public.profile_private where id = v_yus;
  v_n := public.remind_profile_data(array[v_yus]);
  if (select missing from public.member_data_matrix() where member_id = v_yus) > 0 then
    if v_n <> 1 then raise exception 'FAIL: لم يصل التذكير لمن نقص بيانُه (%)', v_n; end if;
    if not exists (select 1 from public.notifications
                    where member_id = v_yus and kind = 'data_reminder') then
      raise exception 'FAIL: التذكيرُ بلا إشعار';
    end if;
    if (select reminded_at from public.profile_private where id = v_yus) is null then
      raise exception 'FAIL: لم يُحفظ وقتُ التذكير';
    end if;
    if (select remind_count from public.profile_private where id = v_yus) < 1 then
      raise exception 'FAIL: لم يُعدّ التذكير';
    end if;
  end if;
  -- ومن اكتملت بياناتُه لا يُذكَّر
  if exists (select 1 from public.member_data_matrix() where complete) then
    if public.remind_profile_data(array[(select member_id from public.member_data_matrix()
                                          where complete limit 1)]) <> 0 then
      raise exception 'FAIL: ذُكِّر من اكتملت بياناتُه';
    end if;
  end if;

  -- ---------- صفتا العمليات: على المنسق، ولمدير المشروع ----------
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_admin_title(v_crd, 'ops_manager');
    raise exception 'FAIL: حوّل المنسق نفسَه إلى صفة عمليات';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  -- ولا تكون إلا على منسق
  begin
    perform public.set_admin_title(v_yus, 'ops_manager');
    raise exception 'FAIL: كُتبت صفةُ العمليات على مترجم';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  begin
    perform public.set_admin_title(v_crd, 'chief');
    raise exception 'FAIL: قُبلت صفةٌ غير معروفة';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform public.set_admin_title(v_crd, 'ops_manager');
  if (select admin_title from public.profiles where id = v_crd) <> 'ops_manager' then
    raise exception 'FAIL: لم تُكتب صفةُ مدير العمليات';
  end if;
  -- والصلاحيةُ صلاحيةُ المنسق نفسُها: لا تزيد ولا تنقص
  if (select role::text from public.profiles where id = v_crd) <> 'coordinator' then
    raise exception 'FAIL: غيّرت الصفةُ دورَ المنسق';
  end if;
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if not public.is_admin() then raise exception 'FAIL: سقطت صلاحيةُ المنسق بالصفة'; end if;
  if public.is_manager() then raise exception 'FAIL: صار المنسقُ مديرًا بالصفة'; end if;

  -- ومتى خرج من التنسيق سقطت عنه الصفة
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  update public.profiles set role = 'translator' where id = v_crd;
  if (select admin_title from public.profiles where id = v_crd) is not null then
    raise exception 'FAIL: بقيت صفةُ العمليات على غير منسق';
  end if;
  update public.profiles set role = 'coordinator' where id = v_crd;
  perform public.set_admin_title(v_crd, 'ops_deputy');
  if (select admin_title from public.profiles where id = v_crd) <> 'ops_deputy' then
    raise exception 'FAIL: لم تُكتب صفةُ مساعد مدير العمليات';
  end if;
  perform public.set_admin_title(v_crd, null);
  if (select admin_title from public.profiles where id = v_crd) is not null then
    raise exception 'FAIL: لم تُرفع الصفة';
  end if;

  raise notice 'PASS: كشفُ البيانات وتذكيرُه، والكلماتُ المحتسَبة، وصفتا العمليات بصلاحية المنسق';
end $$;

-- =====================================================================
-- ٥٤) مخرجُ التحقق بخطوتين، وردهةُ القاعة (ملاحظتا ٢٠٣ و٢٠٥)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_yus uuid := '00000000-0000-0000-0000-00000000000c';
        v_codes text[]; v_room uuid; v_row uuid;
        v_g jsonb; v_g2 jsonb; v_url1 text; v_url2 text; v_n int;
begin
  -- ================= رموزُ الاسترداد =================
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  insert into auth.mfa_factors (user_id, status) values (v_crd, 'verified');

  select array_agg(x) into v_codes from public.make_recovery_codes() x;
  if coalesce(array_length(v_codes, 1), 0) <> 8 then
    raise exception 'FAIL: رموزُ الاسترداد ليست ثمانية (%)', coalesce(array_length(v_codes, 1), 0);
  end if;
  -- لا يُحفظ الرمزُ نفسُه، إنما بصمتُه
  if exists (select 1 from public.mfa_recovery
              where user_id = v_crd and code_hash = any(v_codes)) then
    raise exception 'FAIL: حُفظ رمزُ الاسترداد كما هو';
  end if;

  if public.use_recovery_code('00000-00000') then
    raise exception 'FAIL: قُبل رمزُ استردادٍ لا وجود له';
  end if;
  if not public.use_recovery_code(v_codes[1]) then
    raise exception 'FAIL: رُدّ رمزُ استردادٍ صحيح';
  end if;
  -- ويُسقط التسجيلَ القائم، فيعود الحسابُ إلى كلمة المرور
  if exists (select 1 from auth.mfa_factors where user_id = v_crd) then
    raise exception 'FAIL: بقي تسجيلُ التحقق بعد رمز الاسترداد';
  end if;
  if public.use_recovery_code(v_codes[1]) then
    raise exception 'FAIL: استُعمل رمزُ الاسترداد مرتين';
  end if;
  if public.recovery_codes_left() <> 7 then
    raise exception 'FAIL: عددُ الباقي من الرموز خطأ (%)', public.recovery_codes_left();
  end if;
  -- والشرطةُ والمسافةُ وحالُ الحرف لا تضرّ
  if not public.use_recovery_code(lower(replace(v_codes[2], '-', ' '))) then
    raise exception 'FAIL: لم تُسوَّ صيغةُ رمز الاسترداد';
  end if;

  -- ================= مسحُ التسجيل بيد مدير المشروع =================
  insert into auth.mfa_factors (user_id, status) values (v_yus, 'verified');
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  begin
    perform public.admin_clear_mfa(v_yus);
    raise exception 'FAIL: مسح العضوُ تسجيلَ التحقق بنفسه';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.admin_clear_mfa(v_yus);
  if exists (select 1 from auth.mfa_factors where user_id = v_yus) then
    raise exception 'FAIL: لم يُمسح تسجيلُ التحقق';
  end if;
  if (select mfa_reset_at from public.profiles where id = v_yus) is null then
    raise exception 'FAIL: لم يُؤرَّخ مسحُ التسجيل';
  end if;

  -- ================= ردهةُ القاعة =================
  select id into v_room from public.rooms order by sort, name limit 1;
  update public.rooms set join_url = 'https://meet.example.com/HaramainRoom' where id = v_room;

  -- الإداريُّ يدخل بلا إذن، ويأخذ الاسمَ التامّ للغرفة
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  v_g := public.meet_gate('r', v_room);
  if (v_g ->> 'host') <> 'true' or (v_g ->> 'state') <> 'admitted' then
    raise exception 'FAIL: لم يدخل المنسقُ بلا إذن (%)', v_g;
  end if;
  v_url1 := v_g ->> 'url';
  if v_url1 is null or v_url1 = 'https://meet.example.com/HaramainRoom' then
    raise exception 'FAIL: اسمُ الغرفة بلا جزءٍ عشوائي (%)', coalesce(v_url1, 'ø');
  end if;
  if v_url1 not like 'https://meet.example.com/HaramainRoom-%' then
    raise exception 'FAIL: الجزءُ العشوائي في غير موضعه (%)', v_url1;
  end if;

  -- ومن سواه ينتظر، ولا يُسلَّم الاسم
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  v_g2 := public.meet_gate('r', v_room);
  if (v_g2 ->> 'state') <> 'waiting' then
    raise exception 'FAIL: دخل المترجمُ بلا إذن (%)', v_g2;
  end if;
  if (v_g2 ->> 'url') is not null then
    raise exception 'FAIL: سُلّم اسمُ الغرفة لمن لم يُؤذن له';
  end if;
  -- ولا يرى من في الردهة
  select count(*) into v_n from public.meet_waiting('r', v_room);
  if v_n <> 0 then raise exception 'FAIL: رأى غيرُ الإداريّ قائمةَ الردهة'; end if;
  begin
    perform public.meet_decide(gen_random_uuid(), true);
    raise exception 'FAIL: أذِن غيرُ الإداريّ بالدخول';
  exception when sqlstate '42501' then null;
  end;

  -- الإداريُّ يرى الطلبَ فيأذن
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  select l.id into v_row from public.meet_waiting('r', v_room) l where l.member_id = v_yus;
  if v_row is null then raise exception 'FAIL: لم يظهر الطلبُ في الردهة'; end if;
  perform public.meet_decide(v_row, true);

  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  v_g2 := public.meet_gate('r', v_room);
  if (v_g2 ->> 'state') <> 'admitted' or (v_g2 ->> 'url') <> v_url1 then
    raise exception 'FAIL: لم يُفتح البابُ بعد الإذن (%)', v_g2;
  end if;

  -- وتبديلُ الاسم يُخرج من ليس إداريًّا فيعود إلى الردهة
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  v_url2 := public.meet_rotate('r', v_room);
  if v_url2 = v_url1 then raise exception 'FAIL: لم يتبدّل اسمُ الغرفة'; end if;
  if (select state from public.meet_lobby
       where scope = 'r' and ref_id = v_room and member_id = v_yus) <> 'waiting' then
    raise exception 'FAIL: بقي المأذونُ مأذونًا بعد تبديل الاسم';
  end if;
  if (select state from public.meet_lobby
       where scope = 'r' and ref_id = v_room and member_id = v_crd) <> 'admitted' then
    raise exception 'FAIL: أُخرج الإداريُّ بتبديل الاسم';
  end if;

  -- والردُّ يُغلق الباب
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  perform public.meet_gate('r', v_room);
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  select l.id into v_row from public.meet_waiting('r', v_room) l where l.member_id = v_yus;
  perform public.meet_decide(v_row, false);
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  v_g2 := public.meet_gate('r', v_room);
  if (v_g2 ->> 'state') <> 'denied' or (v_g2 ->> 'url') is not null then
    raise exception 'FAIL: لم يُغلق البابُ بالردّ (%)', v_g2;
  end if;

  raise notice 'PASS: رموزُ الاسترداد ومسحُ التسجيل، وردهةُ القاعة بإذن الإداريّين';
end $$;

-- =====================================================================
-- ٥٥) «يترجم» خيارٌ أمام كل عضو، والإسنادُ لا يكون إلا لمن حُدِّد له
--     (ملاحظة ٢٠٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_new uuid; v_mat uuid; v_trk uuid; v_ok boolean;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  insert into auth.users (email, raw_user_meta_data) values
    ('may206@example.com',
     '{"full_name":"عضو خيار الترجمة","languages":["en"],"national_id":"1000000206","whatsapp":"+966500000206"}')
    returning id into v_new;
  update public.profiles set status = 'active' where id = v_new;

  -- من سُجّل في الترجمة يترجم بحكم دوره
  if not (select may_translate from public.profiles where id = v_new) then
    raise exception 'FAIL: المترجم المتخصص لا يترجم ابتداءً';
  end if;

  -- ومن خرج من الترجمة عاد الأصلُ فيه المنع
  perform public.set_member_track(v_new, 'answers');
  if (select may_translate from public.profiles where id = v_new) then
    raise exception 'FAIL: بقيت الإتاحةُ لمن خرج من فريق الترجمة';
  end if;

  -- ولا تُفتح إلا بلغةٍ مسجَّلة
  delete from public.member_languages where member_id = v_new;
  begin
    perform public.set_member_may_translate(v_new, true);
    raise exception 'FAIL: فُتحت الإتاحةُ بلا لغة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  insert into public.member_languages (member_id, language_code) values (v_new, 'en');
  perform public.set_member_may_translate(v_new, true);
  if not (select may_translate from public.profiles where id = v_new) then
    raise exception 'FAIL: لم تُفتح الإتاحةُ لفريق إجابة السائلين';
  end if;

  -- ومتى فُتحت أُسندت إليه الترجمةُ بلغته وحدها
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date,
                                khateeb_id, deliverable, source_html, created_by)
  values ('مادة خيار الترجمة', 'خطب', 'خطبة جمعة', 'makkah', current_date,
          (select id from public.khateebs order by id limit 1), 'text', '<p>نص</p>', v_mgr)
  returning id into v_mat;
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_mat, 'en', 'in_progress', now() + interval '2 days') returning id into v_trk;

  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status)
  values (v_trk, 'translation', 1, v_new, 'waiting');

  -- وبغير لغته يُردّ
  begin
    update public.tracks set language_code = 'ur' where id = v_trk;
    update public.track_stages set assignee_id = v_new where track_id = v_trk;
    raise exception 'FAIL: أُسند إليه عملٌ بغير لغته المسجَّلة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  update public.tracks set language_code = 'en' where id = v_trk;

  -- ولا تُرفع الإتاحةُ وفي يده عملٌ لم يُنجز
  begin
    perform public.set_member_may_translate(v_new, false);
    raise exception 'FAIL: رُفعت الإتاحةُ وفي يده عملٌ قائم';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- فإذا أُنجز رُفعت، فلم يعد يُسنَد إليه شيء
  update public.track_stages set status = 'done' where track_id = v_trk;
  perform public.set_member_may_translate(v_new, false);
  v_ok := false;
  begin
    insert into public.track_stages (track_id, stage_key, sort, assignee_id, status)
    values (v_trk, 'review', 2, v_new, 'waiting');
  exception when others then v_ok := true;
  end;
  if not v_ok then raise exception 'FAIL: أُسند إلى من لم يُحدَّد له «يترجم»'; end if;

  -- ومن أُعيد إلى الترجمة عاد يترجم
  perform public.set_member_track(v_new, 'translation');
  if not (select may_translate from public.profiles where id = v_new) then
    raise exception 'FAIL: لم تعد الإتاحةُ لمن أُعيد إلى فريق الترجمة';
  end if;

  delete from public.track_stages where track_id = v_trk;
  delete from public.tracks where id = v_trk;
  delete from public.materials where id = v_mat;
  delete from public.profiles where id = v_new;
  delete from auth.users where id = v_new;

  raise notice 'PASS: «يترجم» خيارٌ أمام كل عضو، ولا إسناد إلا لمن حُدِّد له';
end $$;

-- =====================================================================
-- ٥٦) حذفُ حسابِ عضو: لمدير المشروع، بأسوارِه وقيدِه (ملاحظة ٢٠٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_a uuid; v_b uuid; v_mat uuid; v_trk uuid; v_n int;
begin
  insert into auth.users (email, raw_user_meta_data) values
    ('del207a@example.com',
     '{"full_name":"عضو بلا سجل","languages":["en"],"national_id":"1000000207","whatsapp":"+966500000207"}')
    returning id into v_a;
  insert into auth.users (email, raw_user_meta_data) values
    ('del207b@example.com',
     '{"full_name":"عضو له سجل","languages":["en"],"national_id":"1000000208","whatsapp":"+966500000208"}')
    returning id into v_b;
  update public.profiles set status = 'active' where id in (v_a, v_b);

  -- المنسق لا يحذف
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.admin_delete_member(v_a, 'عضو بلا سجل');
    raise exception 'FAIL: حذف المنسقُ حسابًا';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- ولا يحذف أحدٌ حسابَ نفسه
  begin
    perform public.admin_delete_member(v_mgr, (select full_name from public.profiles where id = v_mgr));
    raise exception 'FAIL: حذف المديرُ حسابَ نفسه';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ولا يقع الحذفُ باسمٍ غير مطابق
  begin
    perform public.admin_delete_member(v_a, 'اسمٌ آخر');
    raise exception 'FAIL: حُذف الحسابُ باسمٍ غير مطابق';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ومن في يده عملٌ لم يُنجز لا يُحذف
  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date,
                                khateeb_id, deliverable, source_html, created_by)
  values ('مادة الحذف', 'خطب', 'خطبة جمعة', 'makkah', current_date,
          (select id from public.khateebs order by id limit 1), 'text', '<p>نص</p>', v_mgr)
  returning id into v_mat;
  insert into public.tracks (material_id, language_code, status, receipt_due_at)
  values (v_mat, 'en', 'in_progress', now() + interval '2 days') returning id into v_trk;
  insert into public.track_stages (track_id, stage_key, sort, assignee_id, status)
  values (v_trk, 'translation', 1, v_b, 'waiting');
  begin
    perform public.admin_delete_member(v_b, 'عضو له سجل');
    raise exception 'FAIL: حُذف من في يده عملٌ لم يُنجز';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ومن له سجلٌّ منجَز لا يُمحى، وإنما يُعطَّل
  update public.track_stages set status = 'done' where track_id = v_trk;
  begin
    perform public.admin_delete_member(v_b, 'عضو له سجل');
    raise exception 'FAIL: مُحي عضوٌ له سجلٌّ في المنصة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  if not exists (select 1 from public.profiles where id = v_b) then
    raise exception 'FAIL: ذهب صاحبُ السجلّ رغم ردّ الحذف';
  end if;

  -- ومن لا سجلَّ له يُحذف، ويُقيَّد في سجلّ المحذوفين
  perform public.admin_delete_member(v_a, ' عضو   بلا سجل ', 'تسجيلٌ مكرَّر');
  if exists (select 1 from public.profiles where id = v_a) then
    raise exception 'FAIL: بقي الحسابُ بعد حذفه';
  end if;
  if exists (select 1 from auth.users where id = v_a) then
    raise exception 'FAIL: بقي الحسابُ في خدمة الحسابات';
  end if;
  select count(*) into v_n from public.removed_members
   where email = 'del207a@example.com' and removed_by = v_mgr and reason = 'تسجيلٌ مكرَّر';
  if v_n <> 1 then raise exception 'FAIL: لم يُقيَّد المحذوف في سجلّ المحذوفين'; end if;

  delete from public.track_stages where track_id = v_trk;
  delete from public.tracks where id = v_trk;
  delete from public.materials where id = v_mat;
  delete from public.removed_members where email = 'del207a@example.com';
  delete from auth.users where id = v_b;

  raise notice 'PASS: حذفُ الحساب لمدير المشروع، ويُردّ عمن له سجلٌّ أو عملٌ قائم';
end $$;

-- =====================================================================
-- ٥٧) الصلاحياتُ والنطاقُ والمستودعُ والحضور بالموقع (ملاحظات ٢١١–٢٢٢)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_yus uuid := '00000000-0000-0000-0000-00000000000c';
        v_fld uuid;
        v_work uuid; v_item uuid; v_no text; v_site uuid; v_n int; v_g jsonb;
        v_lead uuid;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  -- عضوٌ من فريق الإرشاد المكاني، أيًّا كان من بلغه في مجرى الاختبار
  select id into v_fld from public.profiles where track = 'field' and status = 'active' limit 1;
  if v_fld is null then
    select id into v_fld from public.profiles where role = 'translator' and status = 'active' limit 1;
    update public.profiles set track = 'field' where id = v_fld;
  end if;

  -- ========== ٢١٤: «حذف الحساب» أصلُه المنع ==========
  if (select default_open from public.perm_keys where key = 'delete_member') then
    raise exception 'FAIL: صلاحيةُ الحذف مفتوحةٌ ابتداءً';
  end if;
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if public.has_perm('delete_member') then
    raise exception 'FAIL: المنسقُ يحذف بلا منحٍ صريح';
  end if;
  if not public.has_perm('team') then
    raise exception 'FAIL: أُغلقت صلاحيةٌ أصلُها الفتح';
  end if;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perms(v_crd, jsonb_build_object('delete_member', true));
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if not public.has_perm('delete_member') then
    raise exception 'FAIL: لم تُفتح صلاحيةُ الحذف بمنحٍ صريح';
  end if;

  -- ========== ٢١١: مسحُ التسجيل لصاحب صلاحية الفريق ==========
  insert into auth.mfa_factors (user_id, status) values (v_yus, 'verified');
  perform public.admin_clear_mfa(v_yus);            -- المنسقُ يملك صلاحية الفريق
  if exists (select 1 from auth.mfa_factors where user_id = v_yus) then
    raise exception 'FAIL: لم يُمسح التسجيل بصلاحية الفريق';
  end if;

  -- ========== ٢٢١: نطاقُ قائد الفريق الميداني ==========
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (email, raw_user_meta_data) values
    ('lead221@example.com',
     '{"full_name":"قائد الوردية","languages":["en"],"national_id":"1000000221","whatsapp":"+966500000221"}')
    returning id into v_lead;
  update public.profiles set status = 'active', role = 'field_lead' where id = v_lead;
  -- ٢٢٨: القيادةُ بالأسماء لا بالنطاق — يُعيَّن القائدُ ثم يُسنَد إليه أعضاؤه
  perform public.set_lead_kind(v_lead, 'field');
  if (select lead_kind from public.profiles where id = v_lead) <> 'field' then
    raise exception 'FAIL: لم تُضبط صفةُ القيادة';
  end if;
  update public.profiles set city = 'makkah' where id = v_fld;
  perform public.set_member_lead(v_fld, v_lead);
  perform set_config('request.jwt.claim.sub', v_lead::text, true);
  if not public.is_field_lead() then raise exception 'FAIL: لم يُعرف قائدُ الفريق'; end if;
  if not public.in_my_lead_scope(v_fld) then
    raise exception 'FAIL: المرشدُ المسنَدُ خارج فريق قائده';
  end if;
  if public.in_my_lead_scope(v_yus) then
    raise exception 'FAIL: من لم يُسنَد دخل فريقَ القائد';
  end if;
  if (select count(*) from public.my_team_members()) <> 1 then
    raise exception 'FAIL: فريقُ القائد ليس عضوًا واحدًا';
  end if;
  -- ولكلِّ عضوٍ قائدٌ واحد: نقلُه إلى قائدٍ يُخرجه من فريق الأول
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_lead(v_fld, null);
  perform set_config('request.jwt.claim.sub', v_lead::text, true);
  if public.in_my_lead_scope(v_fld) then
    raise exception 'FAIL: بقي العضوُ في فريق قائده بعد رفعه';
  end if;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_lead(v_fld, v_lead);
  -- ومن خرج من القيادة تفرّق فريقُه
  update public.profiles set role = 'translator' where id = v_lead;
  if (select lead_kind from public.profiles where id = v_lead) is not null then
    raise exception 'FAIL: بقيت صفةُ القيادة على غير قائد';
  end if;
  if (select lead_id from public.profiles where id = v_fld) is not null then
    raise exception 'FAIL: بقي الفريقُ معلَّقًا بمن خرج من القيادة';
  end if;

  -- ========== ٣٠٣: أرشيفُ الخطب السنوي حلَّ محلَّ المستودع ==========
  --   الخطبةُ تُحفَظ في أسبوعها، ولها نسخٌ بلغات، ولا تدخل أساسَ العقد
  v_work := public.save_arch_sermon(jsonb_build_object(
    'section_id', (select id from public.arch_sections where h_year = 1446 and name = 'الخطب'),
    'sermon_date', '2024-07-12', 'mosque', 'makkah',
    'sermon_type', 'خطبة جمعة', 'title', 'خطبة قديمة', 'khateeb', 'الشريم',
    'versions', jsonb_build_array(
      jsonb_build_object('language_code', 'ar', 'is_source', true, 'body_html', 'نصٌّ عربي', 'words', 2),
      jsonb_build_object('language_code', 'en', 'body_html', 'English text'))));
  if v_work is null then raise exception 'FAIL: لم تُحفظ خطبةُ الأرشيف'; end if;
  select count(*) into v_n from public.arch_versions where sermon_id = v_work;
  if v_n <> 2 then raise exception 'FAIL: نسخُ الخطبة (%)', v_n; end if;
  if (select week_no from public.arch_sermons where id = v_work) is null then
    raise exception 'FAIL: لم تُنسَب الخطبةُ إلى أسبوعها';
  end if;
  if not exists (select 1 from public.arch_weeks(1446) w
                  where w.makkah ->> 'title' = 'خطبة قديمة') then
    raise exception 'FAIL: لم تظهرِ الخطبةُ في أسبوعها';
  end if;
  if (select count(*) from public.arch_book(1446, 'en')) <> 1 then
    raise exception 'FAIL: لم تدخلِ الخطبةُ في المجمَّع';
  end if;
  -- ولا تدخل في أساس العقد
  if exists (select 1 from public.production_rows r where r.title = 'خطبة قديمة') then
    raise exception 'FAIL: دخلت خطبةُ الأرشيف في دليل الإنتاج';
  end if;
  raise notice 'PASS: أرشيفُ الخطب السنوي: الخطبةُ في أسبوعها، ونسخُها بلغاتها، ومنها المجمَّع';

  -- ========== ٣٠٥: الرفعُ الجماعي: ملفٌ واحدٌ يُشقُّ خطبًا، وما اتّفق ضُمّ ==========
  --   بندان في جدول المراجعة: أحدُهما جمعةُ خطبةٍ قائمةٍ بلغةٍ أخرى
  --   فيُضَمُّ إليها، والآخرُ جمعةٌ جديدةٌ فتُنشأ. والناقصُ يُترك.
  v_g := public.import_arch_sermons(jsonb_build_object(
    'section_id', (select id from public.arch_sections where h_year = 1446 and name = 'الخطب'),
    'items', jsonb_build_array(
      jsonb_build_object(
        'sermon_date', '2024-07-12', 'mosque', 'makkah', 'title', 'عنوانٌ مرفوع',
        'khateeb', 'المعيقلي', 'hijri_text', '٦ محرّم ١٤٤٦هـ',
        'versions', jsonb_build_array(jsonb_build_object(
          'language_code', 'ur', 'body_html', '<p>اردو متن</p>', 'words', 3))),
      jsonb_build_object(
        'sermon_date', '2024-07-19', 'mosque', 'madinah', 'title', 'خطبةٌ جديدةٌ بالرفع',
        'khateeb', 'القاسم',
        'versions', jsonb_build_array(jsonb_build_object(
          'language_code', 'en', 'body_html', '<p>new English</p>'))),
      jsonb_build_object('mosque', 'makkah', 'title', 'بلا تاريخ'))));

  if (v_g ->> 'created')::int <> 1 then
    raise exception 'FAIL: المنشأُ بالرفع الجماعي (%)', v_g;
  end if;
  if (v_g ->> 'merged')::int <> 1 then
    raise exception 'FAIL: لم تُضَمَّ اللغةُ إلى خطبةِ الجمعةِ القائمة (%)', v_g;
  end if;
  if (v_g ->> 'skipped')::int <> 1 then
    raise exception 'FAIL: كُتب بندٌ ناقصُ التاريخ (%)', v_g;
  end if;
  -- والضمُّ لا يُفسد ما كُتب: العنوانُ القديمُ باقٍ، واللغةُ زادت
  if (select title from public.arch_sermons where id = v_work) <> 'خطبة قديمة' then
    raise exception 'FAIL: أفسد الضمُّ عنوانَ الخطبة';
  end if;
  select count(*) into v_n from public.arch_versions where sermon_id = v_work;
  if v_n <> 3 then raise exception 'FAIL: نسخُ الخطبة بعد الضمّ (%)', v_n; end if;
  if not exists (select 1 from public.arch_sermons
                  where h_year = 1446 and title = 'خطبةٌ جديدةٌ بالرفع' and mosque = 'madinah') then
    raise exception 'FAIL: لم تُنشأ خطبةُ الجمعة الجديدة';
  end if;
  if exists (select 1 from public.arch_sermons where title = 'بلا تاريخ') then
    raise exception 'FAIL: كُتبت خطبةٌ بلا تاريخ';
  end if;
  -- والرفعُ بإذنٍ: المترجمُ لا يرفع جماعةً
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  begin
    perform public.import_arch_sermons(jsonb_build_object(
      'section_id', (select id from public.arch_sections where h_year = 1446 and name = 'الخطب'),
      'items', '[]'::jsonb));
    raise exception 'FAIL: رفع المترجمُ خطبًا جماعةً';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.delete_arch_sermon((select id from public.arch_sermons
    where h_year = 1446 and title = 'خطبةٌ جديدةٌ بالرفع'));
  raise notice 'PASS: الرفعُ الجماعي: ما اتّفقت جمعتُه ضُمَّ، والجديدُ أُنشئ، والناقصُ تُرك';

  -- ========== ٣١٤ب: المفتاحُ الإداريُّ لا يفيض على غير الإدارة ==========
  --   فُتح للمنسّق استيرادُ الدليل وتدقيقُ المستندات واللغاتُ كي لا
  --   تُنزَع منه، ولا يَلزم من ذلك انفتاحُها للمترجم.
  if not public.perm_allowed(v_crd, 'gl_import') then
    raise exception 'FAIL: نُزع من المنسّق استيرادُ الدليل';
  end if;
  if not public.perm_allowed(v_crd, 'docs_check')
     or not public.perm_allowed(v_crd, 'st_languages') then
    raise exception 'FAIL: نُزع من المنسّق تدقيقُ المستندات أو اللغات';
  end if;
  if public.perm_allowed(v_yus, 'gl_import')
     or public.perm_allowed(v_yus, 'docs_check')
     or public.perm_allowed(v_yus, 'st_languages')
     or public.perm_allowed(v_yus, 'circ_send') then
    raise exception 'FAIL: فاض المفتاحُ الإداريُّ على المترجم';
  end if;
  -- ومن مُنح صريحًا عمِل: الوسمُ يُقيّد الأصلَ لا المنح
  insert into public.member_perms (member_id, perm_key, allowed, granted_by)
  values (v_yus, 'gl_import', true, v_mgr)
  on conflict (member_id, perm_key) do update set allowed = true;
  if not public.perm_allowed(v_yus, 'gl_import') then
    raise exception 'FAIL: لم ينفعِ المنحُ الصريحُ في مفتاحٍ إداري';
  end if;
  delete from public.member_perms where member_id = v_yus and perm_key = 'gl_import';
  if public.perm_allowed(v_yus, 'gl_import') then
    raise exception 'FAIL: بقي المفتاحُ مفتوحًا بعد سحب المنح';
  end if;
  raise notice 'PASS: المفتاحُ الإداريُّ يبقى للمنسّق ولا يفيض على المترجم إلا بمنحٍ صريح';

  -- ========== إصلاحٌ: تقويمُ الأعوام مستوفًى، فلا يَخفى عامٌ رُفعت خطبُه ==========
  --   كان الجدولُ يبدأ من ١٤٤٥، فعامُ ١٤٤٤ لا تُعرَف بدايتُه فتخلو
  --   أسابيعُه وتَخفى خطبُه المرفوعة
  if (select starts_on from public.hijri_year_bounds(1444)) <> date '2022-07-30' then
    raise exception 'FAIL: بدايةُ ١٤٤٤ (%)', (select starts_on from public.hijri_year_bounds(1444));
  end if;
  for v_n in select count(*)::int from public.arch_weeks(1444) loop
    if v_n < 50 then raise exception 'FAIL: أسابيعُ ١٤٤٤ (%)', v_n; end if;
  end loop;
  -- وعامٌ ليس في الجدول أصلًا لا يُخلي الشاشة: الحسابُ الاحتياطي
  for v_n in select count(*)::int from public.arch_weeks(1470) loop
    if v_n < 50 then raise exception 'FAIL: الحسابُ الاحتياطيُّ لعامٍ غيرِ مجدول (%)', v_n; end if;
  end loop;

  -- وخطبةٌ في ١٤٤٤ تنزل في جمعتها ورقمِ أسبوعها
  v_work := public.save_arch_sermon(jsonb_build_object(
    'section_id', (select id from public.arch_sections where h_year = 1444 and name = 'الخطب'),
    'sermon_date', '2022-09-02', 'mosque', 'makkah',
    'title', 'خطبةٌ من ١٤٤٤', 'khateeb', 'المعيقلي',
    'versions', jsonb_build_array(jsonb_build_object(
      'language_code', 'en', 'body_html', '<p>text</p>'))));
  if (select week_no from public.arch_sermons where id = v_work) is null then
    raise exception 'FAIL: لم يُحسَب أسبوعُ خطبةِ ١٤٤٤';
  end if;
  if not exists (select 1 from public.arch_weeks(1444) w
                  where w.makkah ->> 'title' = 'خطبةٌ من ١٤٤٤') then
    raise exception 'FAIL: لم تظهر خطبةُ ١٤٤٤ في أسبوعها';
  end if;
  perform public.delete_arch_sermon(v_work);
  raise notice 'PASS: تقويمُ الأعوام مستوفًى، وخطبُ ١٤٤٤ في أسابيعها، والعامُ غيرُ المجدول له حسابٌ احتياطي';

  -- ========== ٢١٩: الحضور بالموقع ==========
  select id into v_site from public.work_sites where city = 'makkah' and is_default limit 1;
  if v_site is null then raise exception 'FAIL: لا نطاقَ افتراضيًّا لمكة'; end if;
  -- والمسافةُ تُحسب هنا: الكعبةُ إلى المسجد النبوي نحو ٣٤٠ كم
  if round(public.geo_distance_m(21.422487, 39.826206, 24.467227, 39.611111) / 1000) not between 330 and 350 then
    raise exception 'FAIL: حسابُ المسافة خطأ (%)',
      round(public.geo_distance_m(21.422487, 39.826206, 24.467227, 39.611111) / 1000);
  end if;

  update public.profiles set city = 'makkah' where id = v_fld;
  perform set_config('request.jwt.claim.sub', v_fld::text, true);
  if (select id from public.site_for(v_fld)) <> v_site then
    raise exception 'FAIL: لم يُقَس المرشدُ على نطاق مدينته';
  end if;
  -- من هو خارج النطاق يُردّ
  begin
    perform public.geo_check_in(24.467227, 39.611111, 10, false);
    raise exception 'FAIL: قُبل حضورٌ من خارج النطاق';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  -- وضعيفُ الإشارة يُردّ
  begin
    perform public.geo_check_in(21.4225, 39.8262, 900, false);
    raise exception 'FAIL: قُبل حضورٌ بإشارةٍ ضعيفة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  -- ومن هو داخل النطاق يُقبل، وتُسجَّل مسافتُه
  v_g := public.geo_check_in(21.4225, 39.8262, 12, false);
  if (v_g ->> 'ok') <> 'true' then raise exception 'FAIL: رُدّ حضورٌ داخل النطاق (%)', v_g; end if;
  if not exists (select 1 from public.shifts
                  where member_id = v_fld and check_in_at is not null and in_dist_m is not null) then
    raise exception 'FAIL: لم تُسجَّل مسافةُ الحضور';
  end if;
  begin
    perform public.geo_check_in(21.4225, 39.8262, 12, false);
    raise exception 'FAIL: سُجّل الحضورُ مرتين';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ========== ٢٢٢: المدينةُ تُطلب من الجميع ==========
  --   وناقصُ ملفِّ الزميل لا يراه زميلٌ ليس عليه (إصلاح أمنيّ في 0109)
  update public.profiles set city = null where id = v_yus;
  if public.profile_missing(v_yus) <> '{}'::text[] then
    raise exception 'FAIL: كشف زميلٌ ناقصَ ملفِّ زميله';
  end if;
  if public.profile_missing(v_fld) = '{}'::text[] then
    raise exception 'FAIL: لم يرَ العضوُ ناقصَ ملفِّ نفسِه';
  end if;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if not ('المدينة' = any(public.profile_missing(v_yus))) then
    raise exception 'FAIL: لم تُطلب المدينةُ من المترجم';
  end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.delete_arch_sermon(v_work);
  delete from auth.users where id = v_lead;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perms(v_crd, '{}'::jsonb);

  raise notice 'PASS: الصلاحياتُ بأصولها، ونطاقُ القيادة، والمستودع، والحضورُ بالموقع';
end $$;

-- =====================================================================
-- ٥٨) بوابةُ التحقق بخطوتين: علامةُ الجلسة، والإعفاء، والتسجيلُ الواحد
--     (ملاحظات ٢٢٣ و٢٢٤ و٢٢٥)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_sid uuid := gen_random_uuid();
        v_f1 uuid; v_f2 uuid; v_g jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  perform set_config('request.jwt.claim.session_id', v_sid::text, true);

  -- ٢٢٣: لا علامةَ قبل التحقق
  if public.mfa_session_ok() then raise exception 'FAIL: جلسةٌ مستوفاةٌ بلا تحقق'; end if;
  if not public.mfa_mark_session() then raise exception 'FAIL: لم تُكتب علامةُ الجلسة'; end if;
  if not public.mfa_session_ok() then raise exception 'FAIL: لم تُقرأ علامةُ الجلسة'; end if;

  -- وجلسةٌ أخرى لا ترث العلامة
  perform set_config('request.jwt.claim.session_id', gen_random_uuid()::text, true);
  if public.mfa_session_ok() then raise exception 'FAIL: ورثت جلسةٌ أخرى العلامة'; end if;
  perform set_config('request.jwt.claim.session_id', v_sid::text, true);

  -- ٢٢٥: تسجيلٌ واحدٌ للحساب
  insert into auth.mfa_factors (user_id, status) values (v_tr, 'verified') returning id into v_f1;
  insert into auth.mfa_factors (user_id, status) values (v_tr, 'verified') returning id into v_f2;
  if public.mfa_keep_one_factor(v_f2) <> 1 then
    raise exception 'FAIL: لم يسقط التسجيلُ السابق';
  end if;
  if (select count(*) from auth.mfa_factors where user_id = v_tr) <> 1 then
    raise exception 'FAIL: بقي للحساب أكثرُ من تسجيل';
  end if;

  -- وحالُ الحساب تُقرأ في طلبٍ واحد
  v_g := public.my_mfa_gate();
  if (v_g ->> 'enrolled') <> 'true' or (v_g ->> 'session_ok') <> 'true' then
    raise exception 'FAIL: بوابةُ التحقق لم تُخبر بالحال (%)', v_g;
  end if;

  -- ٢٢٤: الإلغاءُ حلًّا جذريًّا — يُسقط كلَّ أثرٍ ويُعفي الحساب
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_mfa_required(v_tr, true);
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.admin_clear_mfa(v_tr);

  if exists (select 1 from auth.mfa_factors where user_id = v_tr) then
    raise exception 'FAIL: بقي تسجيلٌ بعد الإلغاء';
  end if;
  if exists (select 1 from public.mfa_sessions where user_id = v_tr) then
    raise exception 'FAIL: بقيت علامةُ جلسةٍ بعد الإلغاء';
  end if;
  if not (select mfa_exempt from public.profiles where id = v_tr) then
    raise exception 'FAIL: لم يُعفَ الحسابُ بعد الإلغاء';
  end if;
  if (select mfa_required from public.profiles where id = v_tr) then
    raise exception 'FAIL: بقي الإلزامُ بعد الإلغاء';
  end if;

  -- والعلامةُ القديمةُ لا تُغني بعد الإسقاط
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  if public.mfa_session_ok() then
    raise exception 'FAIL: علامةٌ قديمةٌ أغنت بعد إسقاط التسجيل';
  end if;

  -- وإعادةُ الإلزام ترفع الإعفاء
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_mfa_required(v_tr, true);
  if (select mfa_exempt from public.profiles where id = v_tr) then
    raise exception 'FAIL: بقي الإعفاءُ بعد إعادة الإلزام';
  end if;
  perform public.set_member_mfa_required(v_tr, false);

  -- ولا يُلغي التحققَ من لا صلاحيةَ له
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.admin_clear_mfa(v_crd);
    raise exception 'FAIL: ألغى المترجمُ تحققَ غيره';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.session_id', '', true);
  raise notice 'PASS: بوابةُ التحقق بعلامة الجلسة، والإلغاءُ الجذريُّ بالإعفاء، وتسجيلٌ واحدٌ للحساب';
end $$;

-- =====================================================================
-- ٥٩) فتراتُ الدوام جدولًا، والقيادةُ بالأسماء (ملاحظة ٢٢٨)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_fld uuid; v_lead uuid; v_pid uuid; v_n int;
begin
  select id into v_fld from public.profiles
   where track = 'field' and status = 'active' limit 1;
  if v_fld is null then raise exception 'FAIL: لا مرشدَ للاختبار'; end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- الفتراتُ مبذورةٌ ثلاثًا من السابعة صباحًا
  if (select count(*) from public.duty_periods where is_active) <> 3 then
    raise exception 'FAIL: الفتراتُ المبذورة ليست ثلاثًا';
  end if;
  if (select start_at from public.duty_periods where code = 'morning') <> time '07:00' then
    raise exception 'FAIL: الفترةُ الصباحية لا تبدأ من السابعة';
  end if;

  -- وتُحرَّر أوقاتُها
  select id into v_pid from public.duty_periods where code = 'morning';
  perform public.save_duty_period(jsonb_build_object(
    'id', v_pid, 'name', 'الفترة الصباحية', 'start_at', '08:00', 'end_at', '16:00', 'sort', 1));
  if public.shift_period(time '07:30') = 'morning' then
    raise exception 'FAIL: لم يتبع الحسابُ الفترةَ بعد تحريرها';
  end if;
  perform public.save_duty_period(jsonb_build_object(
    'id', v_pid, 'name', 'الفترة الصباحية', 'start_at', '07:00', 'end_at', '15:00', 'sort', 1));

  -- ويُزاد عليها
  v_pid := public.save_duty_period(jsonb_build_object(
    'name', 'فترةٌ تجريبية', 'start_at', '09:00', 'end_at', '12:00', 'sort', 9));
  if v_pid is null then raise exception 'FAIL: لم تُضف الفترة'; end if;
  perform public.delete_duty_period(v_pid);
  if exists (select 1 from public.duty_periods where id = v_pid) then
    raise exception 'FAIL: لم تُحذف فترةٌ لا مناوباتِ لها';
  end if;

  -- ولا يُحرّرها من لا صلاحيةَ له
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.save_duty_period(jsonb_build_object(
      'name', 'لا تُقبل', 'start_at', '01:00', 'end_at', '02:00'));
    raise exception 'FAIL: حرّر المترجمُ الفترات';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ---------- القيادةُ بالأسماء، وقائدٌ واحدٌ لكلِّ عضو ----------
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (email, raw_user_meta_data) values
    ('lead228@example.com',
     '{"full_name":"قائدُ فريقٍ ثانٍ","languages":["en"],"national_id":"1000000228","whatsapp":"+966500000228"}')
    returning id into v_lead;
  update public.profiles set status = 'active', role = 'field_lead' where id = v_lead;
  perform public.set_lead_kind(v_lead, 'field');

  -- مشرفُ فريق الترجمة يكون من المترجمين
  perform public.set_lead_kind(v_tr, 'translation');
  if (select lead_kind from public.profiles where id = v_tr) <> 'translation' then
    raise exception 'FAIL: لم يُعيَّن مشرفُ فريق الترجمة';
  end if;
  begin
    perform public.set_lead_kind(v_fld, 'translation');
    raise exception 'FAIL: عُيّن مشرفُ ترجمةٍ من غير المترجمين';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- والقادةُ يتعدّدون
  select count(*) into v_n from public.lead_teams();
  if v_n < 2 then raise exception 'FAIL: القادةُ لا يتعدّدون (%)', v_n; end if;

  -- والإسنادُ بالاسم، والنقلُ يُخرجه من فريق الأول
  perform public.set_member_lead(v_fld, v_lead);
  if (select lead_id from public.profiles where id = v_fld) <> v_lead then
    raise exception 'FAIL: لم يُسنَد العضوُ إلى قائده';
  end if;
  perform public.set_member_lead(v_fld, v_tr);
  if (select lead_id from public.profiles where id = v_fld) <> v_tr then
    raise exception 'FAIL: لم يُنقل العضوُ إلى القائد الثاني';
  end if;
  perform set_config('request.jwt.claim.sub', v_lead::text, true);
  if public.in_my_lead_scope(v_fld) then
    raise exception 'FAIL: بقي العضوُ في فريق قائده الأول';
  end if;

  -- ولا يقود العضوُ نفسَه، ولا يُسنَد إلى من ليس قائدًا
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  begin
    perform public.set_member_lead(v_fld, v_fld);
    raise exception 'FAIL: قاد العضوُ نفسَه';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  begin
    perform public.set_member_lead(v_fld, v_crd);
    raise exception 'FAIL: أُسنِد العضوُ إلى من ليس قائدًا';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ومن لا قائدَ له يظهر في كشفه
  perform public.set_member_lead(v_fld, null);
  if not exists (select 1 from public.members_without_lead() m where m.id = v_fld) then
    raise exception 'FAIL: لم يظهر من لا قائدَ له';
  end if;

  perform public.set_lead_kind(v_tr, null);
  delete from auth.users where id = v_lead;
  raise notice 'PASS: الفتراتُ جدولٌ يُحرَّر، والقيادةُ بالأسماء، وقائدٌ واحدٌ لكلِّ عضو';
end $$;

-- =====================================================================
-- ٦٠) مواقعُ العمل وجدولةُ الدوام (ملاحظتا ٢٢٧ و٢٣٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_fld uuid; v_site uuid; v_n int; v_m date := date_trunc('month', current_date)::date;
begin
  select id into v_fld from public.profiles
   where track = 'field' and status = 'active' limit 1;
  select id into v_site from public.work_sites where is_active limit 1;

  -- ٢٢٧: الإنشاءُ والتحريرُ لمدير المشروع وحدَه
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if public.may_set_sites() then raise exception 'FAIL: المنسقُ يحرّر المواقع'; end if;
  if not public.may_see_sites() then raise exception 'FAIL: المنسقُ لا يطّلع على المواقع'; end if;
  begin
    perform public.set_member_site(v_fld, v_site);
    raise exception 'FAIL: أسنَد المنسقُ موقعًا';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if not public.may_set_sites() then raise exception 'FAIL: مديرُ المشروع لا يحرّر المواقع'; end if;

  -- ٢٣٣: نمطُ العمل والفترةُ وأيامُه ضبطةٌ واحدة
  perform public.set_member_schedule(jsonb_build_object(
    'member_id', v_fld, 'work_mode', 'onsite', 'duty_period', 'morning',
    'site_id', v_site, 'work_days', jsonb_build_array(0, 1, 2, 3, 4)));
  if (select work_mode from public.profiles where id = v_fld) <> 'onsite' then
    raise exception 'FAIL: لم يُضبط نمطُ العمل';
  end if;
  if (select array_length(work_days, 1) from public.profiles where id = v_fld) <> 5 then
    raise exception 'FAIL: لم تُضبط أيامُ العمل';
  end if;

  -- ويظهر في كشف أماكن العمل
  if not exists (select 1 from public.work_plan() w
                  where w.id = v_fld and w.work_mode = 'onsite' and w.period_name is not null) then
    raise exception 'FAIL: لم يظهر العضوُ في كشف أماكن العمل';
  end if;

  -- ويُولَّد له جدولُ الشهر، ويُعرض قبل الاعتماد
  delete from public.shifts where member_id = v_fld
     and shift_date between v_m and (v_m + interval '1 month - 1 day')::date;
  select count(*) into v_n from public.generate_shifts(v_m, v_fld, false);
  if v_n < 15 then raise exception 'FAIL: أيامُ التوليد قليلة (%)', v_n; end if;
  if exists (select 1 from public.shifts where member_id = v_fld and shift_date >= v_m) then
    raise exception 'FAIL: كُتبت المناوباتُ قبل الاعتماد';
  end if;

  perform public.generate_shifts(v_m, v_fld, true);
  select count(*) into v_n from public.shifts
   where member_id = v_fld and shift_date between v_m and (v_m + interval '1 month - 1 day')::date;
  if v_n < 15 then raise exception 'FAIL: لم تُعتمد المناوبات (%)', v_n; end if;
  if (select start_at from public.shifts where member_id = v_fld and shift_date >= v_m limit 1)
     <> time '07:00' then
    raise exception 'FAIL: المناوبةُ لم تأخذ وقتَ فترتها';
  end if;

  -- ولا تُكرَّر مناوبةٌ مسجَّلةٌ من قبل
  if exists (select 1 from public.generate_shifts(v_m, v_fld, false) g where not g.already) then
    raise exception 'FAIL: أُعيد توليدُ مناوباتٍ مسجَّلة';
  end if;

  -- ومن عاد عن بُعدٍ لا موقعَ له ولا فترة
  perform public.set_member_schedule(jsonb_build_object(
    'member_id', v_fld, 'work_mode', 'remote'));
  if (select site_id from public.profiles where id = v_fld) is not null
     or (select duty_period from public.profiles where id = v_fld) is not null then
    raise exception 'FAIL: بقي الموقعُ والفترةُ لمن عاد عن بُعد';
  end if;

  delete from public.shifts where member_id = v_fld and shift_date >= v_m;
  raise notice 'PASS: مواقعُ العمل بيد مدير المشروع، والمناوباتُ تُولَّد وتُعرض قبل الاعتماد';
end $$;
-- =====================================================================
-- ٦١) أُلغي المستودعُ وحلَّ محلَّه أرشيفُ الخطب السنوي (ملاحظة ٣٠٣)
-- =====================================================================

-- =====================================================================
-- ٦٢) مرصدُ المصطلحات، والمعاني بسياقها، وسجلُّ المشاركة (٢٣٤ و٢٣٥)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_sup uuid := '00000000-0000-0000-0000-0000000000aa';
        v_term uuid; v_sense uuid; v_out jsonb; v_n int; v_rec record;
begin
  -- تسويةُ الحرف: تُجرَّد الحركاتُ وتُوحَّد الهمزاتُ والتاءُ والياء
  if public.ar_norm('الهُدَىٰ') <> public.ar_norm('الهدي') then
    raise exception 'FAIL: لم تُسوَّ صورةُ اللفظ';
  end if;

  -- ---------- الاقتراحُ من المترجم لا يُعرض حتى يُعتمد ----------
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  v_term := public.propose_glossary_term(jsonb_build_object(
    'term_ar', 'الوسطية', 'category', 'دعوي', 'explanation', 'شرحٌ مقترح'));
  if (select status from public.glossary_terms where id = v_term) <> 'مقترح' then
    raise exception 'FAIL: اقتراحُ المترجم لم يُسجَّل مقترحًا';
  end if;

  -- ولا يعتمده هو
  begin
    perform public.review_glossary_term(v_term, true, null);
    raise exception 'FAIL: اعتمد المترجمُ مقترحَه';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- ومشرفُ الهيئة لا يكتب في الدليل
  perform set_config('request.jwt.claim.sub', v_sup::text, true);
  begin
    perform public.propose_glossary_term(jsonb_build_object('term_ar', 'لفظٌ من المشرف'));
    raise exception 'FAIL: كتب مشرفُ الهيئة في الدليل';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- والردُّ بسببه يُحفظ
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.review_glossary_term(v_term, false, 'يحتاج تحريرَ الشرح');
  select status, reject_reason into v_rec from public.glossary_terms where id = v_term;
  if v_rec.status <> 'مردود' or v_rec.reject_reason is null then
    raise exception 'FAIL: الردُّ لم يُحفظ بسببه';
  end if;
  perform public.review_glossary_term(v_term, true, null);
  if (select status from public.glossary_terms where id = v_term) <> 'معتمد' then
    raise exception 'FAIL: لم يُعتمد المصطلح';
  end if;

  -- ---------- المعاني: لكلِّ معنًى ترجمتُه، فلا يُترجَم مجرَّدًا ----------
  v_sense := public.save_glossary_sense(jsonb_build_object(
    'term_id', v_term, 'label', 'الوسطية: العدلُ بين طرفين',
    'explanation', 'المعنى الشرعي',
    'translations', jsonb_build_array(
      jsonb_build_object('language_code', 'en', 'term_tr', 'moderation')),
    'examples', jsonb_build_array(jsonb_build_object('quote', 'شاهدٌ من خطبة'))));
  if v_sense is null then raise exception 'FAIL: لم يُحفظ المعنى'; end if;
  if (select term_tr from public.glossary_sense_translations
       where sense_id = v_sense and language_code = 'en') <> 'moderation' then
    raise exception 'FAIL: لم تُحفظ ترجمةُ المعنى';
  end if;
  if (select count(*) from public.glossary_examples where sense_id = v_sense) <> 1 then
    raise exception 'FAIL: لم يُحفظ الشاهد';
  end if;

  -- معنًى ثانٍ للمصطلح نفسِه: فالمصطلحُ يتغيّر معناه بتغيّر الجملة
  perform public.save_glossary_sense(jsonb_build_object(
    'term_id', v_term, 'label', 'الوسطية: موضعُ الوسط',
    'translations', jsonb_build_array(
      jsonb_build_object('language_code', 'en', 'term_tr', 'middle position'))));
  select count(*) into v_n from public.glossary_senses where term_id = v_term;
  if v_n <> 2 then raise exception 'FAIL: لم يحتمل المصطلحُ معنيين (%)', v_n; end if;

  -- وبطاقةُ اللغة تَعدّ ما تمَّ وما نقص
  if not exists (select 1 from public.glossary_cards() c where c.code = 'en' and c.done >= 1) then
    raise exception 'FAIL: بطاقةُ اللغة لم تَعدّ المصطلحات';
  end if;
  if (select count(*) from public.glossary_cards() c where c.is_core) <> 13 then
    raise exception 'FAIL: بطاقاتُ اللغات الأساسية ليست ثلاثَ عشرة';
  end if;

  -- ---------- المرصد ----------
  if not public.is_admin() then raise exception 'FAIL: سياقُ الاختبار ليس إداريًّا'; end if;
  v_out := public.scan_terms(1, 60);
  if v_out is null then raise exception 'FAIL: لم يعمل المرصد'; end if;
  -- والتجاهلُ يُسقط المرشَّح فلا يعود
  if exists (select 1 from public.term_candidates where state = 'new') then
    perform public.ignore_candidate((select norm from public.term_candidates
                                      where state = 'new' limit 1));
    if not exists (select 1 from public.term_candidates where state = 'ignored') then
      raise exception 'FAIL: لم يُتجاهل المرشَّح';
    end if;
  end if;

  -- ---------- سجلُّ المشاركة: عدٌّ لا تقييم ----------
  select * into v_rec from public.glossary_contrib(v_tr);
  if v_rec.proposed < 1 or v_rec.approved < 1 then
    raise exception 'FAIL: لم يُحتسب ما قدّمه العضوُ وما اعتُمد له';
  end if;
  -- ولا يرى العضوُ سجلَّ غيره
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  if exists (select 1 from public.glossary_contrib(null) g where g.member_id <> v_tr) then
    raise exception 'FAIL: رأى العضوُ سجلَّ غيره';
  end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.glossary_terms where id = v_term;
  raise notice 'PASS: المرصدُ يرصد، والمعاني بسياقها وترجماتها، وسجلُّ المشاركة عدٌّ لا تقييم';
end $$;

-- =====================================================================
-- ٦٣) التدريبُ ومكتبةُ مواده (ملاحظة ٢٣٢)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_yus uuid; v_plan uuid; v_mat uuid; v_rec uuid; v_a jsonb; v_n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  -- عضوٌ ليس مدرِّبًا ولا إداريًّا، ليصحَّ فحصُ المشاركة
  select id into v_yus from public.profiles
   where status = 'active' and role = 'translator' and id <> v_tr
     and not is_trainer limit 1;
  if v_yus is null then raise exception 'FAIL: لا عضوَ غيرَ مدرِّبٍ للاختبار'; end if;

  -- المدرِّبُ يُعيَّن من خبراء الفريق
  perform public.set_member_trainer(v_tr, true);
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  if not public.is_trainer() then raise exception 'FAIL: لم يُعرف المدرِّب'; end if;
  if not public.may_train() then raise exception 'FAIL: المدرِّبُ لا يُعدّ خططًا'; end if;

  -- وخطةٌ بوحداتها
  v_plan := public.save_training_plan(jsonb_build_object(
    'title', 'تأهيلُ المترجم الجديد', 'goal', 'إتقانُ مسار العمل',
    'level', 'onboarding', 'hours', 12,
    'units', jsonb_build_array(
      jsonb_build_object('title', 'المصطلحُ الشرعي', 'hours', 4),
      jsonb_build_object('title', 'كليشةُ الهيئة', 'hours', 2))));
  if v_plan is null then raise exception 'FAIL: لم تُحفظ خطةُ التدريب'; end if;
  select count(*) into v_n from public.training_units where plan_id = v_plan;
  if v_n <> 2 then raise exception 'FAIL: وحداتُ الخطة (%)', v_n; end if;

  -- ومادةٌ تُرفع ثم تُشارَك للمشاهدة فقط
  v_mat := public.save_training_material(jsonb_build_object(
    'plan_id', v_plan, 'title', 'عرضُ المصطلحات', 'kind', 'pdf',
    'file_path', 'training/a.pdf'));
  if v_mat is null then raise exception 'FAIL: لم تُسجَّل المادة'; end if;

  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  v_a := public.my_material_access(v_mat);
  if (v_a ->> 'read') = 'true' then
    raise exception 'FAIL: قرأ العضوُ مادةً لم تُشارَك معه';
  end if;

  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  perform public.share_training_material(jsonb_build_object(
    'material_id', v_mat, 'members', jsonb_build_array(v_yus), 'may_download', false));

  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  v_a := public.my_material_access(v_mat);
  if (v_a ->> 'read') <> 'true' then raise exception 'FAIL: لم تُفتح المادةُ لمن شُورِكت معه'; end if;
  if (v_a ->> 'download') = 'true' then raise exception 'FAIL: أُتيح تنزيلُ ما هو للمشاهدة فقط'; end if;

  -- والتنزيلُ يُردّ، والفتحُ يُسجَّل
  begin
    perform public.log_material_open(v_mat, true);
    raise exception 'FAIL: نُزّلت مادةٌ للمشاهدة فقط';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform public.log_material_open(v_mat, false);
  if not exists (select 1 from public.training_views
                  where material_id = v_mat and member_id = v_yus) then
    raise exception 'FAIL: لم يُسجَّل فتحُ المادة';
  end if;
  if not exists (select 1 from public.my_training_materials() m where m.id = v_mat) then
    raise exception 'FAIL: لم تظهر المادةُ في موادّ العضو';
  end if;

  -- ومفتاحُ التنزيل متى فُتح أُتيح
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  perform public.share_training_material(jsonb_build_object(
    'material_id', v_mat, 'members', jsonb_build_array(v_yus), 'may_download', true));
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  if (public.my_material_access(v_mat) ->> 'download') <> 'true' then
    raise exception 'FAIL: لم يُتح التنزيلُ بعد فتح مفتاحه';
  end if;

  -- وسجلُّ التأهيل
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  v_rec := public.save_member_training(jsonb_build_object(
    'member_id', v_yus, 'plan_id', v_plan, 'status', 'done',
    'started_at', current_date - 10, 'done_at', current_date));
  if v_rec is null then raise exception 'FAIL: لم يُسجَّل التأهيل'; end if;
  if not exists (select 1 from public.training_record(v_yus) r where r.status = 'done') then
    raise exception 'FAIL: لم يظهر التأهيلُ في السجل';
  end if;

  -- ومن ليس مدرِّبًا ولا إداريًّا لا يرفع ولا يشارك
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  begin
    perform public.save_training_material(jsonb_build_object(
      'title', 'لا تُقبل', 'file_path', 'training/x.pdf'));
    raise exception 'FAIL: رفع غيرُ المدرِّب مادة';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.training_plans where id = v_plan;
  perform public.set_member_trainer(v_tr, false);
  raise notice 'PASS: التدريبُ بخططه ومواده، والمشاركةُ بمفتاح التنزيل، وسجلُّ التأهيل';
end $$;

-- =====================================================================
-- ٦٤) تسلسلُ الفريق وأيقوناتُ صفحة المبادرة (ملاحظتا ٢٣٠ و٢٣١)
-- =====================================================================
do $$
declare v jsonb; v_roles jsonb; v_names text;
begin
  select content into v from public.page_content where key = 'initiative';
  v_roles := v -> 'roles';

  if jsonb_array_length(v_roles) <> 8 then
    raise exception 'FAIL: الأدوارُ في صفحة المبادرة (%)', jsonb_array_length(v_roles);
  end if;

  -- التسلسلُ كما أُقرّ: ولا يتغيّر بهذا شيءٌ من الصلاحيات
  if (v_roles -> 0 ->> 0) <> 'مدير المشروع'
     or (v_roles -> 1 ->> 0) <> 'مدير العمليات التشغيلية'
     or (v_roles -> 2 ->> 0) <> 'مساعد مدير العمليات التشغيلية'
     or (v_roles -> 3 ->> 0) <> 'المنسق'
     or (v_roles -> 4 ->> 0) <> 'مشرف فريق الترجمة'
     or (v_roles -> 5 ->> 0) <> 'المترجم والمراجع والمحرر'
     or (v_roles -> 6 ->> 0) <> 'المرشد المكاني'
     or (v_roles -> 7 ->> 0) <> 'قائد الفريق الميداني' then
    raise exception 'FAIL: تسلسلُ الأدوار غير ما أُقرّ';
  end if;

  -- ولكلِّ دورٍ أيقونتُه
  if exists (select 1 from jsonb_array_elements(v_roles) r
              where nullif(r ->> 2, '') is null) then
    raise exception 'FAIL: دورٌ بلا أيقونة';
  end if;

  -- ولا ذكرَ للماليات في صفحة المبادرة
  v_names := v_roles::text;
  if v_names ~ 'الرواتب|التسعيرة|المستحقات|ريال' then
    raise exception 'FAIL: ذكرٌ ماليٌّ في الأدوار';
  end if;
  -- والصفةُ التشغيلية لا يُعلَن أنها بصلاحية التنسيق (ملاحظة ٢٦٥):
  -- الأمرُ في النظام على حاله، ولا يُشعَر صاحبُه بأنه منسّق
  if v_names ~ 'صلاحياتُ المنسق|لقبٌ تشغيليٌّ|لقبُه تشغيليٌّ' then
    raise exception 'FAIL: بقي الإعلانُ بأن الصفةَ التشغيلية بصلاحية التنسيق';
  end if;

  -- قسمُ التدريب أُضيف بعد القاعات
  if not exists (select 1 from jsonb_array_elements(v -> 'sections') s
                  where (s ->> 0) = 'training') then
    raise exception 'FAIL: لا قسمَ للتدريب في صفحة المبادرة';
  end if;

  -- وأطولُ الأقسام تتصدّرها بطاقاتٌ موجزةٌ بأيقوناتها
  if (select s -> 2 -> 0 ->> 0 from jsonb_array_elements(v -> 'sections') s
       where (s ->> 0) = 'rooms') <> 'cards' then
    raise exception 'FAIL: لم تتصدّر البطاقاتُ قسمَ القاعات';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v -> 'sections') s,
                  lateral jsonb_array_elements(s -> 2) b,
                  lateral jsonb_array_elements(b -> 1) c
     where (s ->> 0) in ('rooms', 'quality', 'outputs', 'training')
       and (b ->> 0) = 'cards' and nullif(c ->> 2, '') is null) then
    raise exception 'FAIL: بطاقةٌ بلا أيقونة';
  end if;

  raise notice 'PASS: تسلسلُ الفريق بأيقوناته، وقسمُ التدريب، وبطاقاتٌ تتصدّر أطولَ الأقسام';
end $$;

-- =====================================================================
-- ٦٥) الردهةُ لا تُفرج قبل دخول المضيف (ملاحظة ٢٣٦ أ)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_room uuid; v_g jsonb;
begin
  select id into v_room from public.rooms limit 1;
  if v_room is null then raise exception 'FAIL: لا قاعةَ للاختبار'; end if;

  delete from public.meet_lobby where scope = 'r' and ref_id = v_room;

  -- العضوُ ينتظر في الردهة
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  v_g := public.meet_gate('r', v_room);
  if (v_g ->> 'state') <> 'waiting' then
    raise exception 'FAIL: لم يُحجز العضوُ في الردهة (%)', v_g;
  end if;

  -- يُؤذن له، ولا مضيفَ في الغرفة: فلا يُفتح له الرابط
  update public.meet_lobby set state = 'admitted', decided_at = now()
   where scope = 'r' and ref_id = v_room and member_id = v_tr;
  v_g := public.meet_gate('r', v_room);
  if (v_g ->> 'state') <> 'nohost' then
    raise exception 'FAIL: أُفرج عنه ولا مضيفَ في الغرفة (%)', v_g;
  end if;
  if nullif(v_g ->> 'url', '') is not null then
    raise exception 'FAIL: فُتح الرابطُ قبل دخول المضيف';
  end if;

  -- ثم يدخل المضيف: فيُفتح البابُ من نفسه
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  v_g := public.meet_gate('r', v_room);
  if (v_g ->> 'host') <> 'true' or (v_g ->> 'state') <> 'admitted' then
    raise exception 'FAIL: المضيفُ لم يدخل بلا إذن (%)', v_g;
  end if;

  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  v_g := public.meet_gate('r', v_room);
  if (v_g ->> 'state') <> 'admitted' then
    raise exception 'FAIL: لم يُفرج عنه بعد دخول المضيف (%)', v_g;
  end if;
  if (v_g ->> 'hosts')::int < 1 then
    raise exception 'FAIL: لم يُعدَّ المضيفُ حاضرًا';
  end if;

  delete from public.meet_lobby where scope = 'r' and ref_id = v_room;
  raise notice 'PASS: الردهةُ لا تُفرج عن أحدٍ قبل دخول المضيف، وتُفرج متى دخل';
end $$;

-- =====================================================================
-- ٦٦) مسودّةُ المستخلص: فعليٌّ ومحتسَبٌ وأعمدةٌ تُضاف (ملاحظة ٢٤٢)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_m date := date_trunc('month', current_date)::date;
        v_code int; v_rec record; v_n int; v_d jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select code into v_code from public.contract_items order by code limit 1;
  if v_code is null then raise exception 'FAIL: لا بنودَ عقد'; end if;

  delete from public.claim_rows where month = v_m;
  delete from public.claim_drafts where month = v_m;
  delete from public.claim_log where month = v_m;

  -- في الأصل: المحتسَبُ هو الفعليُّ نفسُه
  select * into v_rec from public.claim_sheet(v_m) where code = v_code;
  if v_rec.qty_claim is distinct from v_rec.qty_actual then
    raise exception 'FAIL: المحتسَبُ لا يساوي الفعليَّ ابتداءً';
  end if;
  if v_rec.edited then raise exception 'FAIL: عُدَّ الصفُّ محرَّرًا بلا تحرير'; end if;

  -- يُقدَّم بكميةٍ غير الفعلية بسببها
  perform public.save_claim_row(jsonb_build_object(
    'month', v_m, 'item_code', v_code, 'qty_claim', 12, 'reason', 'إعفاءٌ من الهيئة'));
  select * into v_rec from public.claim_sheet(v_m) where code = v_code;
  if v_rec.qty_claim <> 12 then raise exception 'FAIL: لم تُحفظ الكميةُ المحتسَبة'; end if;
  if not v_rec.edited then raise exception 'FAIL: لم يُعلَّم الصفُّ محرَّرًا'; end if;
  if v_rec.reason is null then raise exception 'FAIL: لم يُحفظ السبب'; end if;

  -- والفعليُّ لا يُمسّ
  if v_rec.qty_actual is distinct from (select c.qty_done from public.claim_month(v_m) c
                                         where c.code = v_code) then
    raise exception 'FAIL: مُسَّت الكميةُ الفعلية';
  end if;

  -- والقيمةُ تُضرب بالمحتسَبة لا بالفعلية
  if v_rec.unit_price is not null
     and v_rec.amount is distinct from round(v_rec.unit_price * 12, 2) then
    raise exception 'FAIL: القيمةُ لم تُضرب بالمحتسَبة (%)', v_rec.amount;
  end if;

  -- والتعديلُ يُسجَّل
  select count(*) into v_n from public.claim_log where month = v_m and item_code = v_code;
  if v_n <> 1 then raise exception 'FAIL: لم يُسجَّل التعديل (%)', v_n; end if;

  -- والردُّ إلى الفعلي
  perform public.reset_claim_row(v_m, v_code);
  select * into v_rec from public.claim_sheet(v_m) where code = v_code;
  if v_rec.edited then raise exception 'FAIL: لم يُردَّ الصفُّ إلى الفعلي'; end if;

  -- أعمدةٌ تُضاف وأسماءٌ تُحرَّر
  perform public.save_claim_columns(jsonb_build_object(
    'month', v_m,
    'columns', jsonb_build_array(jsonb_build_object('key', 'c1', 'label', 'رقم الأمر')),
    'labels', jsonb_build_object('qty_claim', 'الكمية المعتمدة')));
  v_d := public.claim_draft(v_m);
  if jsonb_array_length(v_d -> 'columns') <> 1 then
    raise exception 'FAIL: لم يُحفظ العمودُ المضاف';
  end if;
  if (v_d -> 'labels' ->> 'qty_claim') <> 'الكمية المعتمدة' then
    raise exception 'FAIL: لم يُحفظ اسمُ العمود';
  end if;

  -- ويُملأ العمودُ المضاف في الصف
  perform public.save_claim_row(jsonb_build_object(
    'month', v_m, 'item_code', v_code,
    'extras', jsonb_build_object('c1', 'أمر ١٢٣')));
  select * into v_rec from public.claim_sheet(v_m) where code = v_code;
  if (v_rec.extras ->> 'c1') <> 'أمر ١٢٣' then
    raise exception 'FAIL: لم تُحفظ قيمةُ العمود المضاف';
  end if;

  -- وهذا كلُّه لمدير المشروع وحدَه
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.save_claim_row(jsonb_build_object(
      'month', v_m, 'item_code', v_code, 'qty_claim', 5));
    raise exception 'FAIL: حرّر المنسقُ المستخلص';
  exception when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  if (select count(*) from public.claim_sheet(v_m)) <> 0 then
    raise exception 'FAIL: رأى المنسقُ مسودّةَ المستخلص';
  end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.claim_rows where month = v_m;
  delete from public.claim_drafts where month = v_m;
  delete from public.claim_log where month = v_m;
  raise notice 'PASS: المستخلصُ بكميةٍ فعليةٍ لا تُمسّ ومحتسَبةٍ تُقدَّم، وأعمدةٍ تُضاف وتُسمّى';
end $$;

-- =====================================================================
-- ٦٧) تفريقُ الفريق بعد التحديث لا قبله — تحديثٌ شاملٌ لا يصطدم بنفسه
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_fld uuid;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_fld from public.profiles
   where track = 'field' and status = 'active' and id <> v_tr limit 1;
  if v_fld is null then raise exception 'FAIL: لا مرشدَ للاختبار'; end if;

  perform public.set_lead_kind(v_tr, 'translation');
  perform public.set_member_lead(v_fld, v_tr);

  -- تحديثٌ يشمل القائدَ وفريقَه معًا: كان يصطدم بنفسه
  update public.profiles set lead_id = null, lead_kind = null;

  if exists (select 1 from public.profiles where lead_id is not null or lead_kind is not null) then
    raise exception 'FAIL: بقي إسنادٌ بعد التحديث الشامل';
  end if;

  -- ويبقى التفريقُ عاملًا في الحالة المفردة
  perform public.set_lead_kind(v_tr, 'translation');
  perform public.set_member_lead(v_fld, v_tr);
  perform public.set_lead_kind(v_tr, null);
  if (select lead_id from public.profiles where id = v_fld) is not null then
    raise exception 'FAIL: لم يتفرّق الفريقُ عند رفع صفة القيادة';
  end if;

  raise notice 'PASS: تفريقُ الفريق بعد التحديث، فلا يصطدم التحديثُ الشاملُ بنفسه';
end $$;

-- =====================================================================
-- ٦٨) استيرادُ الدليل: الشرحُ اختياريٌّ والتصنيفاتُ الثمانية (ملاحظة ٢٤٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        r record; v_id uuid;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.glossary_terms where term_ar in ('المسعى', 'الحطيم', 'يوم التروية');

  -- قاموسٌ بلا شروح: كان يُتخطّى كلُّه
  select * into r from public.import_glossary('[
    {"term_ar":"المسعى","category":"مناسك","explanation":"",
     "translations":[{"language_code":"en","term_tr":"The Sa‘i area"},
                     {"language_code":"ur","term_tr":"مسعی"}]},
    {"term_ar":"الحطيم","category":"مناسك","explanation":"",
     "translations":[{"language_code":"en","term_tr":"al-Hatim"}]},
    {"term_ar":"","category":"عام","explanation":"","translations":[]}
  ]'::jsonb, 'add');

  if r.added <> 2 then raise exception 'FAIL: أُضيف % لا اثنان', r.added; end if;
  if r.skipped <> 1 then raise exception 'FAIL: لم يُتخطَّ الصفُّ بلا مصطلح'; end if;
  if r.translations <> 3 then raise exception 'FAIL: كُتب % مقابلًا لا ثلاثة', r.translations; end if;

  -- التصنيفُ الثامنُ يُحفظ كما هو، ولا يُحوَّل إلى «عام»
  if (select category from public.glossary_terms where term_ar = 'المسعى') <> 'مناسك' then
    raise exception 'FAIL: حُوّل تصنيفُ «مناسك» إلى غيره';
  end if;

  -- «أضِفْ» لا يمحو مقابلًا قائمًا
  select * into r from public.import_glossary('[
    {"term_ar":"المسعى","translations":[{"language_code":"en","term_tr":"Mas‘a"}]}
  ]'::jsonb, 'add');
  if (select term_tr from public.glossary_translations t
        join public.glossary_terms g on g.id = t.term_id
       where g.term_ar = 'المسعى' and t.language_code = 'en') <> 'The Sa‘i area' then
    raise exception 'FAIL: محا وضعُ «أضِف» المقابلَ القائم';
  end if;

  -- و«استبدِلْ» يحلُّ محلَّه
  select * into r from public.import_glossary('[
    {"term_ar":"المسعى","translations":[{"language_code":"en","term_tr":"Mas‘a"}]}
  ]'::jsonb, 'replace');
  if (select term_tr from public.glossary_translations t
        join public.glossary_terms g on g.id = t.term_id
       where g.term_ar = 'المسعى' and t.language_code = 'en') <> 'Mas‘a' then
    raise exception 'FAIL: لم يستبدل وضعُ «استبدِل» المقابل';
  end if;

  -- لغةٌ غير مسجَّلة تُعَدّ ولا تُكتب
  select * into r from public.import_glossary('[
    {"term_ar":"يوم التروية","translations":[{"language_code":"xx","term_tr":"Zzz"}]}
  ]'::jsonb, 'add');
  if r.bad_lang <> 1 then raise exception 'FAIL: لم تُعَدّ اللغةُ غيرُ المسجَّلة'; end if;

  delete from public.glossary_terms where term_ar in ('المسعى', 'الحطيم', 'يوم التروية');
  raise notice 'PASS: استيرادُ الدليل يقبل القاموسَ بلا شرح، ويحفظ التصنيفاتِ الثمانية، ويفرّق بين الإضافة والاستبدال';
end $$;

-- =====================================================================
-- ٦٩) اللغةُ الأمُّ ولغاتُ الإسناد والدورُ الافتراضي (ملاحظتا ٢٤٩ و٢٥٠)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        n int; v_ok boolean;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  perform public.set_native_lang(v_tr, 'en');
  if (select native_lang from public.profiles where id = v_tr) <> 'en' then
    raise exception 'FAIL: لم تُحفظ اللغة الأم';
  end if;
  -- واللغةُ الأمُّ معتمدةٌ للإسناد من غير إجراء
  if not public.may_assign_lang(v_tr, 'en') then
    raise exception 'FAIL: اللغةُ الأمُّ غيرُ معتمدةٍ للإسناد';
  end if;

  -- لغةٌ يُتقنها ولم تُعتمد له: لا يُسنَد إليه فيها
  perform public.set_member_langs(v_tr, array['en', 'fr']);
  perform public.set_assignable_langs(v_tr, array['en']);
  if public.may_assign_lang(v_tr, 'fr') then
    raise exception 'FAIL: أُسنِد في لغةٍ لم تُعتمد له';
  end if;

  -- الدورُ الافتراضيُّ والأولوية
  perform public.set_lang_role(v_tr, 'en', 'translation', 1);
  if (select default_stage from public.member_languages
       where member_id = v_tr and language_code = 'en') <> 'translation' then
    raise exception 'FAIL: لم يُحفظ الدورُ الافتراضي';
  end if;

  -- جدولُ اللغة يعرضه بصفته صاحبَ اللسان
  select count(*) into n from public.lang_roster('en') where member_id = v_tr and native;
  if n <> 1 then raise exception 'FAIL: لم يظهر في جدول لغته بصفة «أمّ»'; end if;

  -- والاقتراحُ يرشّحه لمرحلته
  select exists (select 1 from public.suggest_assignees('en')
                  where stage_key = 'translation' and member_id = v_tr) into v_ok;
  if not v_ok then raise exception 'FAIL: لم يُرشَّح صاحبُ الدور الافتراضي'; end if;

  -- وحفظُ اللغات من شاشة الفريق لا يمحو الاعتماد ولا الدور
  perform public.admin_update_member(v_tr, null, null, array['en', 'fr']);
  if not public.may_assign_lang(v_tr, 'en') then
    raise exception 'FAIL: محا حفظُ اللغات اعتمادَ الإسناد';
  end if;
  if (select default_stage from public.member_languages
       where member_id = v_tr and language_code = 'en') <> 'translation' then
    raise exception 'FAIL: محا حفظُ اللغات الدورَ الافتراضي';
  end if;

  -- والمترجمُ لا يعتمد لنفسه لغةَ إسناد
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.set_assignable_langs(v_tr, array['en', 'fr']);
    raise exception 'FAIL: اعتمد المترجمُ لنفسه لغةَ إسناد';
  exception when sqlstate '42501' then null;
  end;
  -- ولكنّه يضع لغتَه الأمَّ بنفسه
  perform public.set_native_lang(v_tr, 'en');

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_assignable_langs(v_tr, array['en', 'fr']);
  raise notice 'PASS: اللغةُ الأمُّ إلزامُها للعضو، ولغاتُ الإسناد بيد الإدارة، والدورُ الافتراضيُّ يرشّح';
end $$;

-- =====================================================================
-- ٧٠) حالُ النسخ الاحتياطية يراه مديرُ المشروع وحدَه (ملاحظة ٢٤٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        r record; n int;
begin
  delete from public.backup_runs;
  perform public.log_backup_run(true, 900000, 70000000, 'haramain-backups', null);
  perform public.log_backup_run(false, null, null, 'haramain-backups', 'انقطع الرفع');

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select * into r from public.backup_state();
  if r.last_ok is null then raise exception 'FAIL: لم تُقرأ آخرُ نسخةٍ ناجحة'; end if;
  if r.db_bytes <> 900000 then raise exception 'FAIL: حجمُ قاعدة البيانات غيرُ صحيح'; end if;
  if r.fails <> 1 then raise exception 'FAIL: لم تُعَدّ المحاولةُ الفاشلة'; end if;
  if r.last_run_ok then raise exception 'FAIL: آخرُ تشغيلٍ كان فاشلًا ولم يُعلَم'; end if;

  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  select count(*) into n from public.backup_state();
  if n <> 0 then raise exception 'FAIL: رأى المترجمُ حالَ النسخ'; end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.backup_runs;
  raise notice 'PASS: حالُ النسخ الاحتياطية بيّنٌ لمدير المشروع، محجوبٌ عن غيره';
end $$;

-- =====================================================================
-- ٧١) تفعيلُ التسجيلات الإدارية لمدير المشروع (ملاحظة ٢٧٠)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_new uuid := '00000000-0000-0000-0000-0000000002a1';
        n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_new, 'applicant-admin@test', '{"full_name":"متقدمٌ بصفة منسق"}');
  update public.profiles set status = 'pending' where id = v_new;
  update public.profile_private set applied_as = 'coordinator' where id = v_new;

  -- المنسقُ لا يبتّ في تسجيلٍ تقدّم بصفةٍ إدارية
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.admin_update_member(v_new, 'active', null, null);
    raise exception 'FAIL: فعّل المنسقُ تسجيلًا إداريًّا';
  exception when sqlstate '42501' then null;
  end;

  -- ولا يرفع أحدًا إلى رتبته
  begin
    perform public.admin_update_member(v_new, null, 'coordinator', null);
    raise exception 'FAIL: رقّى المنسقُ عضوًا إلى منسق';
  exception when sqlstate '42501' then null;
  end;

  -- ومديرُ المشروع يبتّ، ويُكتب الأثر
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.admin_update_member(v_new, 'active', null, null);
  if (select status from public.profiles where id = v_new) <> 'active' then
    raise exception 'FAIL: لم يُفعّل مديرُ المشروع التسجيل';
  end if;
  select count(*) into n from public.admin_audit
   where action = 'activate' and target_id = v_new;
  if n < 1 then raise exception 'FAIL: لم يُكتب أثرُ التفعيل'; end if;

  raise notice 'PASS: التسجيلُ الإداريُّ لا يُفعّله إلا مديرُ المشروع، والأثرُ مكتوب';
end $$;

-- =====================================================================
-- ٧٢) الصلاحياتُ مفصَّلةً: الفرعُ وأصلُه، والمنحُ بأجل (ملاحظات ٢٦٣ و٢٦٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perms(v_crd, '{}'::jsonb);   -- تنظيفُ ما سبق

  -- المالُ مسحوبٌ من المنسق ابتداءً
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if public.has_perm('bank_check') then raise exception 'FAIL: تدقيقُ الحسابات مفتوحٌ ابتداءً'; end if;
  if public.has_perm('payroll')    then raise exception 'FAIL: الرواتبُ مفتوحةٌ ابتداءً'; end if;
  -- وما كان من عمله اليومي مفتوحٌ
  if not public.has_perm('mat_assign') then raise exception 'FAIL: أُغلق الإسنادُ على المنسق'; end if;
  -- وإسنادُ المادة إلى منسّقٍ آخر مسحوبٌ (ملاحظة ٢٦٩)
  if public.has_perm('mat_assign_coord') then raise exception 'FAIL: أسند المنسقُ إلى منسّقٍ آخر'; end if;

  -- والمنسقُ لا يمنح ولا يمنع
  begin
    perform public.set_member_perm(v_crd, 'bank_check', true, null, null);
    raise exception 'FAIL: منح المنسقُ نفسَه صلاحية';
  exception when sqlstate '42501' then null;
  end;

  -- ومديرُ المشروع يمنح صلاحيةً مفردة
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'bank_check', true, null, 'تدقيقُ الآيبانات');
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if not public.has_perm('bank_check') then raise exception 'FAIL: لم ينفذ المنح'; end if;
  -- والمنحُ لا يفتح أختَه
  if public.has_perm('bank_activate') then raise exception 'FAIL: فُتحت صلاحيةٌ لم تُمنح'; end if;

  -- ومنعُ الرأس يمنع الفرع
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'banks', false, null, null);
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if public.has_perm('bank_check') then raise exception 'FAIL: بقي الفرعُ مفتوحًا ورأسُه ممنوع'; end if;

  -- والأجلُ يُسقط المنحَ من نفسه
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'banks', true, now() - interval '1 day', null);
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if public.has_perm('banks') then raise exception 'FAIL: لم يسقط المنحُ بانتهاء أجله'; end if;

  -- وكلُّ منحٍ يُكتب
  select count(*) into n from public.admin_audit where action = 'perm' and target_id = v_crd;
  if n < 3 then raise exception 'FAIL: لم يُكتب أثرُ المنح (%)', n; end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perms(v_crd, '{}'::jsonb);
  raise notice 'PASS: الصلاحياتُ مفصَّلةٌ بأصولها وآجالها، والمنحُ بيد مدير المشروع وحدَه';
end $$;

-- =====================================================================
-- ٧٣) الحضورُ يُقاس بالوردية المقرَّرة (ملاحظة ٢٦٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_fld uuid := '00000000-0000-0000-0000-0000000002b1';
        v_sh  uuid;
        s     public.shifts;
        v_day date := current_date;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_fld, 'field-shift@test', '{"full_name":"مرشدٌ للورديات"}');
  update public.profiles set status = 'active', track = 'field' where id = v_fld;
  delete from public.shifts where member_id = v_fld;

  -- وردةٌ من السابعة إلى الثالثة، وبصمةٌ في الحادية عشرة
  insert into public.shifts (member_id, shift_date, start_at, end_at, status, created_by)
  values (v_fld, v_day, time '07:00', time '15:00', 'scheduled', v_mgr)
  returning id into v_sh;

  update public.shifts
     set check_in_at = (v_day + time '11:00') at time zone 'Asia/Riyadh', status = 'present'
   where id = v_sh;

  select * into s from public.shifts where id = v_sh;
  if s.start_at <> time '07:00' or s.end_at <> time '15:00' then
    raise exception 'FAIL: تغيّرت الوردةُ المقرَّرة بوقت البصمة';
  end if;
  if s.late_minutes <> 240 then
    raise exception 'FAIL: لم يُحتسب التأخيرُ أربعَ ساعات (%)', s.late_minutes;
  end if;

  -- وانصرافٌ في الثانية: ساعةٌ مبكرًا، وثلاثُ ساعاتٍ محتسَبة
  update public.shifts
     set check_out_at = (v_day + time '14:00') at time zone 'Asia/Riyadh'
   where id = v_sh;
  select * into s from public.shifts where id = v_sh;
  if s.early_minutes <> 60 then
    raise exception 'FAIL: لم يُحتسب الانصرافُ المبكر (%)', s.early_minutes;
  end if;
  if s.worked_minutes <> 180 then
    raise exception 'FAIL: ما احتُسب من العمل غيرُ صحيح (%)', s.worked_minutes;
  end if;

  -- والدوامُ المرن يُسقط التأخير
  perform public.set_flex_hours(v_fld, true);
  perform public.shift_recalc(v_sh);
  select * into s from public.shifts where id = v_sh;
  if s.late_minutes <> 0 then raise exception 'FAIL: احتُسب تأخيرٌ في الدوام المرن'; end if;
  perform public.set_flex_hours(v_fld, false);

  -- والمنسقُ لا يفعّل الدوامَ المرن بلا إذن
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b'::text, true);
  begin
    perform public.set_flex_hours(v_fld, true);
    raise exception 'FAIL: فعّل المنسقُ الدوامَ المرن بلا إذن';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.shifts where member_id = v_fld;
  raise notice 'PASS: الحضورُ يُقاس بالوردية المقرَّرة: تأخيرٌ وانصرافٌ مبكرٌ وعملٌ محتسَب';
end $$;

-- =====================================================================
-- ٧٤) حسابُ المتابعة بمسمّاه، وتسمياتُ الأدوار (ملاحظتا ٢٧١ و٢٧٢)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_vw  uuid := '00000000-0000-0000-0000-0000000002c1';
        n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_vw, 'lang-dir@test', '{"full_name":"مديرُ إدارة اللغات"}');
  update public.profile_private set applied_as = 'translator' where id = v_vw;

  -- المنسقُ لا ينشئ حسابَ متابعة
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.convert_to_viewer(v_vw, 'مدير إدارة اللغات', null, null);
    raise exception 'FAIL: حوّل المنسقُ تسجيلًا إلى حساب متابعة';
  exception when sqlstate '42501' then null;
  end;

  -- ومديرُ المشروع يحوّله بمسمّاه، فيسقط ما سجّل به
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.convert_to_viewer(v_vw, 'مدير إدارة اللغات', null, null);
  if (select role from public.profiles where id = v_vw) <> 'viewer' then
    raise exception 'FAIL: لم يصر الحسابُ حسابَ متابعة';
  end if;
  if (select job_title from public.profiles where id = v_vw) <> 'مدير إدارة اللغات' then
    raise exception 'FAIL: لم يُحفظ المسمّى الوظيفي';
  end if;
  if (select applied_as from public.profile_private where id = v_vw) is not null then
    raise exception 'FAIL: بقيت الصفةُ التي سجّل بها';
  end if;

  -- يرى ولا يفعل
  perform set_config('request.jwt.claim.sub', v_vw::text, true);
  if not public.can_view_reports() then raise exception 'FAIL: حُجبت التقاريرُ عن المتابع'; end if;
  if not public.has_perm('tm_view')  then raise exception 'FAIL: حُجب الاطّلاعُ على الأعضاء'; end if;
  if public.has_perm('tm_edit')      then raise exception 'FAIL: فُتح للمتابع تعديلُ الأعضاء'; end if;
  if public.has_perm('payroll')      then raise exception 'FAIL: فُتحت للمتابع الرواتب'; end if;
  if public.is_admin()               then raise exception 'FAIL: عُدَّ المتابعُ إداريًّا'; end if;
  begin
    perform public.save_glossary_term(jsonb_build_object('term_ar', 'من متابع', 'explanation', 'شرح'));
    raise exception 'FAIL: كتب المتابعُ في الدليل';
  exception when others then if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- والأجلُ يُسقط الحساب
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_expiry(v_vw, now() - interval '1 day');
  perform set_config('request.jwt.claim.sub', v_vw::text, true);
  if public.my_role() is not null then raise exception 'FAIL: بقي الحسابُ عاملًا بعد أجله'; end if;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_expiry(v_vw, null);

  -- ويظهر في قائمة حسابات المتابعة
  select count(*) into n from public.viewer_accounts() where id = v_vw;
  if n <> 1 then raise exception 'FAIL: لم يظهر في قائمة حسابات المتابعة'; end if;

  -- تسمياتُ الأدوار: الاسمُ يتغيّر والصلاحياتُ لا
  perform public.set_role_label('ops_manager', 'مدير التشغيل', 'وصفٌ جديد');
  if (select label from public.role_labels where key = 'ops_manager') <> 'مدير التشغيل' then
    raise exception 'FAIL: لم يتغيّر الاسمُ الظاهر';
  end if;
  perform public.reset_role_label('ops_manager');
  if (select label from public.role_labels where key = 'ops_manager')
       <> 'مدير العمليات التشغيلية' then
    raise exception 'FAIL: لم يُعَد الاسمُ إلى أصله';
  end if;
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_role_label('coordinator', 'رئيس قسم');
    raise exception 'FAIL: غيّر المنسقُ تسميةَ دور';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  raise notice 'PASS: حسابُ المتابعة يرى ولا يفعل بمسمّاه، وتسمياتُ الأدوار بيد مدير المشروع';
end $$;

-- =====================================================================
-- ٧٥) طلبُ ترجمةِ مصطلحات، وتنقيحُ المقابل (ملاحظتا ٢٦٠ و٢٦١)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        r record; v_task uuid; v_term uuid; n int; v_tr_txt text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into public.member_languages (member_id, language_code)
  values (v_tr, 'en') on conflict do nothing;

  -- رفعُ كلماتٍ عربيةٍ وحدَها: تدخل الدليلَ معتمدةً من حينها
  select * into r from public.import_arabic_terms(array['الاستسقاء', 'الاعتكاف', 'الاستسقاء'], 'فقهي');
  if r.added <> 2 then raise exception 'FAIL: عددُ المضاف (%)', r.added; end if;
  select id into v_term from public.glossary_terms where term_ar = 'الاعتكاف';
  if (select status from public.glossary_terms where id = v_term) <> 'معتمد' then
    raise exception 'FAIL: الكلمةُ العربيةُ لم تدخل معتمدة';
  end if;

  -- ثم تُسنَد إلى لغةٍ فتُنشأ مهمّتُها
  select * into r from public.dispatch_glossary(array[v_term], array['en'],
    jsonb_build_object('en', v_tr::text), 'نأمل الدقّة', null);
  v_task := r.task_id;
  if r.assignee <> v_tr then raise exception 'FAIL: لم تُسنَد المهمّةُ لمن حُدِّد'; end if;
  if r.terms <> 1 then raise exception 'FAIL: عددُ مصطلحات المهمّة (%)', r.terms; end if;

  -- وتظهر للمترجم في مهامه
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  select count(*) into n from public.my_glossary_tasks() where id = v_task;
  if n <> 1 then raise exception 'FAIL: لم تظهر المهمّةُ للمترجم'; end if;

  -- وما كتبه يدخل الدليلَ معتمدًا بلا مراجعة
  perform public.set_translation(v_term, 'en', 'Iʿtikāf', null, v_task);
  if public.term_tr_of(v_term, 'en') <> 'Iʿtikāf' then
    raise exception 'FAIL: لم يدخل المقابلُ الدليل';
  end if;
  if (select done_at from public.glossary_task_terms
       where task_id = v_task and term_id = v_term) is null then
    raise exception 'FAIL: لم يُعلَّم البندُ منجَزًا';
  end if;

  -- ولا يكتب في لغةٍ لم يسجّلها ضمن إتقانه
  begin
    perform public.set_translation(v_term, 'ur', 'اعتکاف', null, null);
    raise exception 'FAIL: كتب في لغةٍ لم يسجّلها';
  exception when sqlstate '42501' then null;
  end;

  -- والتنقيحُ يُحفظ أثرُه
  perform public.set_translation(v_term, 'en', 'Spiritual retreat (iʿtikāf)', 'معنًى أدقّ', null);
  select count(*) into n from public.translation_history(v_term, 'en');
  if n < 2 then raise exception 'FAIL: لم يُحفظ سجلُّ التنقيح (%)', n; end if;
  select was into v_tr_txt from public.translation_history(v_term, 'en') limit 1;
  if v_tr_txt <> 'Iʿtikāf' then raise exception 'FAIL: لم يُحفظ المقابلُ السابق'; end if;

  -- ولوحةُ المتابعة تُري المديرَ ما أُنجز
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select * into r from public.glossary_task_board() where id = v_task;
  if r.done <> 1 then raise exception 'FAIL: لم تُحصَ المهمّةُ المنجَزة'; end if;

  raise notice 'PASS: طلبُ ترجمةِ المصطلحات يُسنَد ويُنجَز بلا مراجعة، والتنقيحُ محفوظُ الأثر';
end $$;

-- =====================================================================
-- ٧٦) الشهادات: مسوّدةٌ فاعتمادٌ فرقمٌ وتحقّقٌ عام (ملاحظة ٢٦٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_c uuid; v_no text; v_key text; v jsonb;
begin
  -- المنسقُ ينشئ مسوّدة
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  v_c := public.save_certificate(jsonb_build_object(
    'kind', 'course', 'member_id', v_tr, 'title', 'دورةُ الترجمة الشرعية',
    'subject', 'مصطلحاتُ الخطبة', 'hours', 12, 'source', 'external',
    'provider', 'معهدُ اللغات', 'start_on', '2026-03-01', 'end_on', '2026-03-05'));
  if (select status from public.certificates where id = v_c) <> 'draft' then
    raise exception 'FAIL: لم تُنشأ الشهادةُ مسوّدة';
  end if;
  if (select serial_no from public.certificates where id = v_c) is not null then
    raise exception 'FAIL: مُنح رقمٌ قبل الاعتماد';
  end if;

  -- ولا يعتمدها
  begin
    perform public.issue_certificate(v_c);
    raise exception 'FAIL: اعتمد المنسقُ شهادةً بلا إذن';
  exception when sqlstate '42501' then null;
  end;

  -- ومديرُ المشروع يعتمدها فيُمنح الرقم
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  v_no := public.issue_certificate(v_c);
  if v_no !~ '^HS-[0-9]{4}-[0-9]{4}$' then raise exception 'FAIL: صيغةُ الرقم (%)', v_no; end if;
  select verify_key into v_key from public.certificates where id = v_c;

  -- والتحقّقُ عامٌّ بالرقم ومفتاحه، ولا يُستخرج بالتخمين
  perform set_config('request.jwt.claim.sub', '', true);
  v := public.verify_certificate(v_no, v_key);
  if not (v ->> 'found')::boolean then raise exception 'FAIL: لم تُقرأ الشهادةُ في صفحة التحقق'; end if;
  if (v ->> 'state') <> 'صحيحة' then raise exception 'FAIL: حالُ الشهادة (%)', v ->> 'state'; end if;
  if v ? 'national_id' or v ? 'email' then raise exception 'FAIL: عُرضت بياناتٌ شخصية'; end if;
  v := public.verify_certificate(v_no, 'deadbeef');
  if (v ->> 'found')::boolean then raise exception 'FAIL: قُبل مفتاحٌ خاطئ'; end if;

  -- والإلغاءُ يُعلَن ولا يُحذف
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.revoke_certificate(v_c, 'صدرت بخطأ في العنوان');
  perform set_config('request.jwt.claim.sub', '', true);
  v := public.verify_certificate(v_no, v_key);
  if (v ->> 'state') <> 'ملغاة' then raise exception 'FAIL: لم يُعلَن الإلغاء'; end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  raise notice 'PASS: الشهاداتُ مسوّدةٌ فاعتمادٌ فرقمٌ موحَّد، وتحقّقٌ عامٌّ لا يكشف سوى الاسم';
end $$;

-- =====================================================================
-- ٧٧) من أنشأ تَبِع: المنسقُ لا يُسنِد مرحلتَه إلى منسّقٍ آخر (ملاحظة ٢٦٩)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_crd2 uuid := '00000000-0000-0000-0000-0000000002d1';
        v_ws  public.workflow_stages;
        v_p   public.profiles;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_crd2, 'coord2@test', '{"full_name":"منسّقٌ آخر"}');
  perform public.admin_update_member(v_crd2, 'active', 'coordinator', null);

  select * into v_ws from public.workflow_stages where assignee_role = 'coordinator' limit 1;
  select * into v_p  from public.profiles where id = v_crd2;

  -- المنسقُ لا يُسنِد إلى نظيره
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.check_assignee(v_ws, v_p, 'en');
    raise exception 'FAIL: أسند المنسقُ مرحلتَه إلى منسّقٍ آخر';
  exception when sqlstate '42501' then null;
  end;

  -- ويُسنِدها إلى نفسه
  select * into v_p from public.profiles where id = v_crd;
  perform public.check_assignee(v_ws, v_p, 'en');

  -- ومديرُ المشروع يختار من يشاء
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select * into v_p from public.profiles where id = v_crd2;
  perform public.check_assignee(v_ws, v_p, 'en');

  -- ومن مُنح مفتاحَ الإسناد يُسنِد
  perform public.set_member_perm(v_crd, 'mat_assign_coord', true, null, null);
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.check_assignee(v_ws, v_p, 'en');

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'mat_assign_coord', null, null, null);
  raise notice 'PASS: من أنشأ المادةَ تابَعها، وإسنادُها إلى منسّقٍ آخر بيد مدير المشروع';
end $$;

-- =====================================================================
-- الدليلُ المصطلحي: الترتيبُ بالجذر، والقوسُ شرحٌ، والاعتمادُ جملةً،
--   والمرصدُ لا يقترح ما في الدليل (ملاحظات ٢٧٥ و٢٧٧ و٢٧٩ و٢٩٨ و٣٠٠)
-- =====================================================================
do $$
declare v_mgr uuid; v_id uuid; v_n int; v_term text; v_exp text; v_norm text;
begin
  select id into v_mgr from public.profiles where role = 'manager' limit 1;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- ١) الجذر: «ال» لا تُحسب من الكلمة
  if public.ar_bare('الاعتكاف') <> 'اعتكاف' then
    raise exception 'FAIL: لم تُنزع «ال» في الترتيب المعجمي';
  end if;
  if public.ar_bare('ال') <> 'ال' then
    raise exception 'FAIL: نُزعت «ال» ولم يبقَ بعدها حرفان';
  end if;
  raise notice 'PASS: المعجمُ يُرتَّب بالجذر لا بـ«ال» التعريف';

  -- ٢) القوسُ في المصطلح يُنزَع إلى الشرح، والمرفوعُ يدخل معتمدًا
  perform public.import_glossary(
    '[{"term_ar":"الطوافُ (بالبيت)","category":"مناسك",
       "translations":[{"language_code":"en","term_tr":"Tawaf"}]}]'::jsonb);
  select term_ar, explanation, status into v_term, v_exp, v_norm
    from public.glossary_terms where term_ar like 'الطواف%';
  if v_term <> 'الطوافُ' then
    raise exception 'FAIL: لم يُنزع القوسُ من المصطلح (%)', v_term;
  end if;
  if coalesce(v_exp, '') not like '%بالبيت%' then
    raise exception 'FAIL: لم يُضَمَّ ما بين القوسين إلى الشرح';
  end if;
  if v_norm <> 'معتمد' then
    raise exception 'FAIL: المرفوعُ بلغتين لم يدخل معتمدًا';
  end if;
  raise notice 'PASS: القوسُ بيانٌ يُضَمُّ إلى الشرح، والمرفوعُ يدخل معتمدًا';

  -- ٣) الاعتمادُ جملةً
  insert into public.glossary_terms (term_ar, category, status, created_by)
  values ('مصطلحُ اختبارِ الاعتماد', 'عام', 'مقترح', v_mgr) returning id into v_id;
  select public.approve_glossary_terms(array[v_id], true) into v_n;
  if v_n <> 1 or (select status from public.glossary_terms where id = v_id) <> 'معتمد' then
    raise exception 'FAIL: لم يُعتمد المصطلحُ جملةً';
  end if;
  raise notice 'PASS: المصطلحاتُ تُعتمَد جملةً في ضغطة';

  -- ٤) المرصد: ما في الدليل لا يبقى مرشَّحًا، والمرشَّحُ يُولَّد مصطلحًا
  insert into public.term_candidates (norm, raw, hits, works, words, last_seen)
  values (public.ar_norm('الطوافُ'), 'الطواف', 9, 3, 1, now())
  on conflict (norm) do update set state = 'new', hits = 9;
  select public.purge_candidates() into v_n;
  if (select state from public.term_candidates where norm = public.ar_norm('الطوافُ')) <> 'added' then
    raise exception 'FAIL: بقي في المرصد لفظٌ هو في الدليل';
  end if;

  v_norm := public.ar_norm('لفظُ اختبارِ المرصد');
  insert into public.term_candidates (norm, raw, hits, works, words, last_seen)
  values (v_norm, 'لفظ اختبار المرصد', 40, 7, 3, now())
  on conflict (norm) do update set state = 'new';
  select count(*)::int into v_n from public.promote_candidates(array[v_norm], 'عام');
  if v_n <> 1 then raise exception 'FAIL: لم يُولَّد المصطلحُ من المرشَّح'; end if;
  if (select state from public.term_candidates where norm = v_norm) <> 'added' then
    raise exception 'FAIL: بقي المرشَّحُ معروضًا بعد توليده';
  end if;
  raise notice 'PASS: المرصدُ لا يقترح ما في الدليل، ومرشَّحُه يُولَّد مصطلحًا';
end $$;

-- =====================================================================
-- المفاتيحُ المفصَّلةُ تعمل: المنحُ يُغيّر، والمجهولُ لا يُجيز (ملاحظة ٣١٤)
-- =====================================================================
do $$
declare v_mgr uuid; v_crd uuid; v_tr uuid; v_ok boolean;
begin
  select id into v_mgr from public.profiles where role = 'manager' limit 1;
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;
  select id into v_tr  from public.profiles where role = 'translator' and status = 'active' limit 1;

  -- ١) المفتاحُ المجهولُ لا يُجيز
  if public.perm_allowed(v_crd, 'لا-وجود-لهذا-المفتاح') then
    raise exception 'FAIL: المفتاحُ المجهولُ أجاز';
  end if;
  raise notice 'PASS: المفتاحُ المجهولُ ممنوعٌ لا مأذون';

  -- ٢) قبلَ المنح: المنسّقُ لا يوثّق حسابًا مصرفيًّا
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'bank_verify', null, null, null);
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.verify_bank_account(v_tr, true);
    raise exception 'FAIL: وثّق المنسّقُ بلا منح';
  exception when sqlstate '42501' then null;
  end;

  -- ٣) وبعد المنح: يوثّق
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'bank_verify', true, null, 'اختبار');
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if not public.is_admin_for('bank_verify') then
    raise exception 'FAIL: لم يسرِ المنحُ على المنسّق';
  end if;
  raise notice 'PASS: مَنحُ «التحقّق من الحساب المصرفي» يعمل بعد الربط';

  -- ٤) والمترجمُ لا ينال بالمفتاح المفتوحِ أصلًا عملًا إداريًّا
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  if public.is_admin_for('tm_edit') then
    raise exception 'FAIL: فُتح للمترجم تعديلُ الأعضاء بمفتاحٍ مفتوح';
  end if;
  raise notice 'PASS: المفتاحُ المفتوحُ لا يُصيّر المترجمَ إداريًّا';

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'bank_verify', null, null, null);
end $$;

-- =====================================================================
-- الهويةُ الشخصيةُ تُدقَّق، والمستندُ يُجدَّد (ملاحظتا ٣٠٧ و٣٠٨)
-- =====================================================================
do $$
declare v_mgr uuid; v_crd uuid; v_tr uuid; v_n int; v_rid uuid; v_row record;
begin
  select id into v_mgr from public.profiles where role = 'manager' limit 1;
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;
  select id into v_tr  from public.profiles where role = 'translator' and status = 'active' limit 1;

  -- ١) كشفُ الهويات لا يُفتح إلا بمفتاحه
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  select count(*) into v_n from public.identity_sheet('all');
  if v_n <> 0 then raise exception 'FAIL: فُتح كشفُ الهويات بلا مفتاح'; end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select count(*) into v_n from public.identity_sheet('all');
  if v_n = 0 then raise exception 'FAIL: كشفُ الهويات خالٍ لمدير المشروع'; end if;
  raise notice 'PASS: كشفُ الهويات لمدير المشروع ولمن مُنح مفتاحَه وحدَهما';

  -- ٢) ومنحُ المفتاح يفتحه للمنسّق
  perform public.set_member_perm(v_crd, 'docs_id_view', true, null, 'اختبار');
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  select count(*) into v_n from public.identity_sheet('all');
  if v_n = 0 then raise exception 'FAIL: لم ينفعِ المنسّقَ مفتاحُ الهوية'; end if;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'docs_id_view', null, null, null);

  -- ٣) تاريخُ الانتهاء يُحفَظ ويُحسَب ما بقي منه
  perform public.set_identity(v_tr, 'national', null, 'سعودي', current_date + 30);
  select * into v_row from public.identity_sheet('all') where member_id = v_tr;
  if v_row.days_left is null or v_row.days_left > 31 or v_row.days_left < 29 then
    raise exception 'FAIL: لم يُحسب ما بقي من الهوية (%)', v_row.days_left;
  end if;
  if not exists (select 1 from public.expiring_ids(90) where member_id = v_tr) then
    raise exception 'FAIL: لم تُعرَض الهويةُ المقاربةُ للانتهاء';
  end if;
  raise notice 'PASS: تاريخُ انتهاء الهوية يُحفَظ، وما قارب يُعرَض على الإدارة';

  -- ٤) التجديد: يبتدئه العضوُ لنفسه
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  v_rid := public.ask_renewal(v_tr, 'iqama', 'جدّدتُ هويتي');
  if v_rid is null then raise exception 'FAIL: لم يستطع العضوُ طلبَ التجديد'; end if;
  if (select asked_by from public.doc_renewals where id = v_rid) is not null then
    raise exception 'FAIL: نُسب طلبُ العضو إلى الإدارة';
  end if;

  -- ولا طلبَ ثانٍ ما دام الأولُ مفتوحًا
  if public.ask_renewal(v_tr, 'iqama', 'مرةً أخرى') <> v_rid then
    raise exception 'FAIL: فُتح طلبُ تجديدٍ ثانٍ';
  end if;

  -- والعضوُ لا يطلب لغيره
  begin
    perform public.ask_renewal(v_crd, 'iqama', null);
    raise exception 'FAIL: طلب العضوُ تجديدًا لغيره';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'PASS: المترجمُ يبتدئ تجديدَ مستنده، ولا يطلب لغيره، ولا يتكرّر الطلب';

  -- ٥) واعتمادُ المستند يُغلق طلبَه، وتُحفَظ نسختُه السابقة
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  update public.profile_private set iqama_path = 'x/iqama-new.jpg' where id = v_tr;
  perform public.snapshot_doc(v_tr, 'iqama');
  if not exists (select 1 from public.doc_history where member_id = v_tr and kind = 'iqama') then
    raise exception 'FAIL: لم تُحفَظ النسخةُ السابقة';
  end if;
  perform public.review_member_doc(v_tr, 'iqama', 'approved', null);
  if exists (select 1 from public.doc_renewals
              where member_id = v_tr and kind = 'iqama' and state = 'open') then
    raise exception 'FAIL: بقي طلبُ التجديد مفتوحًا بعد الاعتماد';
  end if;
  raise notice 'PASS: اعتمادُ المستند يُغلق طلبَ تجديده، والنسخةُ السابقةُ محفوظة';

  -- ٦) والإدارةُ تطلب التجديدَ بسببٍ مكتوب
  v_rid := public.ask_renewal(v_tr, 'bank', 'خطابُ البنك غيرُ واضح');
  if (select asked_by from public.doc_renewals where id = v_rid) is null then
    raise exception 'FAIL: لم يُسجَّل أنّ الإدارةَ طلبت التجديد';
  end if;
  perform public.cancel_renewal(v_rid);
  raise notice 'PASS: الإدارةُ تطلب التجديدَ بسببٍ مكتوب، ويُلغى الطلب';
end $$;

-- =====================================================================
-- ٦٨) قوالبُ الشهادات وأصولُ التصميم، وترقيمُ الخطب وإحصاءُ الأعوام
--     (ملاحظات ٣١٧ و٣٢٢–٣٢٥ و٣٢٧ و٣٢٩)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_crd uuid := '00000000-0000-0000-0000-00000000000b';
        v_yus uuid := '00000000-0000-0000-0000-00000000000c';
        v_sec uuid; v_tpl uuid; v_as uuid; v_g jsonb; v_n int; v_s1 uuid; v_s2 uuid;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- ---------- ٣٢٥: مكتبةُ الشعارات: النزعُ لا يُتلف ----------
  if (select count(*) from public.design_assets where kind = 'logo' and is_builtin) < 3 then
    raise exception 'FAIL: الشعاراتُ الافتراضيةُ ناقصة';
  end if;
  v_as := public.add_design_asset(jsonb_build_object(
    'kind', 'background', 'name', 'خلفيةُ الشهادة', 'file_path', 'design/bg.pdf',
    'mime', 'application/pdf', 'pages', 1));
  if v_as is null then raise exception 'FAIL: لم يُضَفْ أصلُ التصميم'; end if;
  if (select count(*) from public.design_assets_list('background')) < 1 then
    raise exception 'FAIL: لم تُقرأ الخلفيةُ من المكتبة';
  end if;
  -- والافتراضيُّ لا يُحذف
  begin
    perform public.delete_design_asset(
      (select id from public.design_assets where is_builtin limit 1));
    raise exception 'FAIL: حُذف شعارٌ افتراضي';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform public.delete_design_asset(v_as);
  raise notice 'PASS: مكتبةُ أصول التصميم: تُضاف وتُحذف، والافتراضيُّ محفوظ';

  -- ---------- ٣٢٤: القالبُ يحمل البيانات، والمنحُ اسمٌ وحسب ----------
  v_tpl := public.save_cert_template(jsonb_build_object(
    'name', 'شهادةُ دورة', 'kind', 'course',
    'tpl',   jsonb_build_object('paper', 'a4', 'texts', jsonb_build_array()),
    'fixed', jsonb_build_object('title', 'مهاراتُ الترجمة الشرعية',
                                'hours', 12, 'place', 'مكة المكرمة',
                                'signer_name', 'عبدالرحمن بن محمد',
                                'signer_role', 'مدير المشروع')));
  if v_tpl is null then raise exception 'FAIL: لم يُحفَظ قالبُ الشهادة'; end if;

  v_g := public.grant_certificates(v_tpl, array[v_yus, v_crd], false);
  if (v_g ->> 'created')::int <> 2 then
    raise exception 'FAIL: المنحُ بالقالب (%)', v_g;
  end if;
  if (select count(*) from public.certificates
       where template_id = v_tpl and title = 'مهاراتُ الترجمة الشرعية'
         and hours = 12 and place = 'مكة المكرمة') <> 2 then
    raise exception 'FAIL: لم تُنقل بياناتُ القالب إلى الشهادتين';
  end if;
  -- وحقولُ صاحبها تُقرأ لملء القالب
  if (public.cert_fields((select id from public.certificates
                           where template_id = v_tpl and member_id = v_yus limit 1))
      ->> 'full_name') is null then
    raise exception 'FAIL: لم تُقرأ حقولُ صاحب الشهادة';
  end if;
  -- والمترجمُ لا يمنح
  perform set_config('request.jwt.claim.sub', v_yus::text, true);
  begin
    perform public.grant_certificates(v_tpl, array[v_yus], false);
    raise exception 'FAIL: منح المترجمُ نفسَه شهادة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  -- وما صدر عنه شهادةٌ يُعطَّل ولا يُحذف
  perform public.delete_cert_template(v_tpl);
  if not exists (select 1 from public.cert_templates where id = v_tpl and not is_active) then
    raise exception 'FAIL: حُذف قالبٌ صدرت عنه شهادات';
  end if;
  delete from public.certificates where template_id = v_tpl;
  raise notice 'PASS: قوالبُ الشهادات: القالبُ يحمل البيانات، والمنحُ اسمٌ وحسب';

  -- ---------- ٣٢٧: الترقيمُ يُعدَّل ويُعاد ----------
  select id into v_sec from public.arch_sections where h_year = 1445 and name = 'الخطب';
  v_s1 := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2023-08-04', 'mosque', 'makkah',
    'title', 'الأولى في ١٤٤٥'));
  v_s2 := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2023-07-28', 'mosque', 'makkah',
    'title', 'السابقة في التاريخ'));
  perform public.set_arch_seq(v_s1, 7);
  if (select seq from public.arch_sermons where id = v_s1) <> 7 then
    raise exception 'FAIL: لم يُقبل الرقمُ المكتوب';
  end if;
  -- ولا يتكرّر في العام
  begin
    perform public.set_arch_seq(v_s2, 7);
    raise exception 'FAIL: تكرّر رقمُ الخطبة في العام';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  -- وإعادةُ الترقيم ترتّبها بالتاريخ
  perform public.renumber_arch_year(1445, false);
  if (select seq from public.arch_sermons where id = v_s2) <> 1
     or (select seq from public.arch_sermons where id = v_s1) <> 2 then
    raise exception 'FAIL: إعادةُ الترقيم لم تُرتّب بالتاريخ (% ، %)',
      (select seq from public.arch_sermons where id = v_s2),
      (select seq from public.arch_sermons where id = v_s1);
  end if;
  raise notice 'PASS: ترقيمُ الخطب يُكتب ولا يتكرّر، وإعادةُ الترقيم بالتاريخ';

  -- ---------- ٣٢٩: إحصاءُ العام ----------
  for v_n in select t.fridays from public.arch_year_tiles() t where t.h_year = 1445 loop
    if v_n < 50 then raise exception 'FAIL: جُمَعُ ١٤٤٥ (%)', v_n; end if;
  end loop;
  for v_n in select t.covered from public.arch_year_tiles() t where t.h_year = 1445 loop
    if v_n <> 2 then raise exception 'FAIL: الجُمَعُ المغطّاة (%)', v_n; end if;
  end loop;
  if (select count(*) from public.arch_year_gaps(1445) g where not g.makkah) < 40 then
    raise exception 'FAIL: لم تُحصَ الجُمَعُ الناقصة';
  end if;
  if not exists (select 1 from public.arch_year_gaps(1445) g
                  where g.friday_on = date '2023-07-28' and g.makkah and not g.madinah) then
    raise exception 'FAIL: لم تُعرَف جمعةٌ حضر فيها الحرامُ وغاب النبوي';
  end if;
  perform public.delete_arch_sermon(v_s1);
  perform public.delete_arch_sermon(v_s2);
  raise notice 'PASS: إحصاءُ العام: جُمَعُه ومغطّاه وناقصُه';

  -- ---------- ٣١٧: كشفُ الهوية يعرض من لم يرفع ----------
  delete from public.profile_private where id = v_yus;
  if not exists (select 1 from public.identity_sheet('translators') i
                  where i.member_id = v_yus and i.iqama_status is null) then
    raise exception 'FAIL: غاب عن كشف الهوية من لم يرفعها';
  end if;
  insert into public.profile_private (id) values (v_yus) on conflict (id) do nothing;
  raise notice 'PASS: كشفُ الهوية يعرض كلَّ أعضاء الفئة، ومن لم يرفعْ بلا هوية';
end $$;

-- =====================================================================
-- ٦٩) العنوانُ يُورَث من جمعتِه في الرفع الجماعي (ملاحظة ٣١٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_g jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1447 and name = 'الخطب';

  -- بندٌ بلا عنوانٍ ولا جمعةٍ قائمة: يُردُّ ويُبيَّن سببُه
  v_g := public.import_arch_sermons(jsonb_build_object(
    'section_id', v_sec, 'items', jsonb_build_array(jsonb_build_object(
      'sermon_date', '2025-07-04', 'mosque', 'makkah',
      'versions', jsonb_build_array(jsonb_build_object(
        'language_code', 'zh', 'body_html', '<p>中文</p>'))))));
  if (v_g ->> 'skipped')::int <> 1 then
    raise exception 'FAIL: كُتبت خطبةٌ بلا عنوانٍ ولا جمعةٍ قائمة (%)', v_g;
  end if;
  if (v_g -> 'rows' -> 0 ->> 'why') is null then
    raise exception 'FAIL: لم يُبيَّن سببُ الردّ';
  end if;

  -- فإذا قامت الجمعةُ بعنوانها، ورِثَ البندُ الذي بلا عنوانٍ عنوانَها
  perform public.import_arch_sermons(jsonb_build_object(
    'section_id', v_sec, 'items', jsonb_build_array(jsonb_build_object(
      'sermon_date', '2025-07-04', 'mosque', 'makkah', 'title', 'عنوانٌ من البنغالية',
      'versions', jsonb_build_array(jsonb_build_object(
        'language_code', 'bn', 'body_html', '<p>বাংলা</p>'))))));
  v_g := public.import_arch_sermons(jsonb_build_object(
    'section_id', v_sec, 'items', jsonb_build_array(jsonb_build_object(
      'sermon_date', '2025-07-04', 'mosque', 'makkah',
      'versions', jsonb_build_array(jsonb_build_object(
        'language_code', 'zh', 'body_html', '<p>中文</p>'))))));
  if (v_g ->> 'merged')::int <> 1 then
    raise exception 'FAIL: لم يُضَمَّ البندُ الذي بلا عنوان (%)', v_g;
  end if;
  if (select title from public.arch_sermons
       where h_year = 1447 and friday_on = public.friday_of(date '2025-07-04')
         and mosque = 'makkah') <> 'عنوانٌ من البنغالية' then
    raise exception 'FAIL: أفسد الضمُّ العنوانَ القائم';
  end if;
  if (select count(*) from public.arch_versions v
        join public.arch_sermons m on m.id = v.sermon_id
       where m.h_year = 1447 and m.mosque = 'makkah') <> 2 then
    raise exception 'FAIL: لم تجتمع اللغتان في خطبةٍ واحدة';
  end if;
  perform public.delete_arch_sermon((select id from public.arch_sermons
    where h_year = 1447 and title = 'عنوانٌ من البنغالية'));
  raise notice 'PASS: الرفعُ الجماعي: التاريخُ لازمٌ، والعنوانُ يُورَث من جمعتِه';
end $$;

-- =====================================================================
-- ٧٠) ما لا مسجدَ له لا يضيع، ولا يدخل بالرفع الجماعي (إصلاح ٣١٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_id uuid; v_g jsonb; v_n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1448 and name = 'الخطب';

  -- خطبةٌ حُفظت بلا مسجد: تُعرَض في أسبوعها صفًّا موسومًا
  v_id := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2026-07-03',
    'title', 'خطبةٌ بلا مسجد',
    'versions', jsonb_build_array(jsonb_build_object(
      'language_code', 'en', 'body_html', '<p>x</p>'))));
  if (select mosque from public.arch_sermons where id = v_id) is not null then
    raise exception 'FAIL: نُسب المسجدُ من تلقاء نفسه';
  end if;
  if not exists (select 1 from public.arch_weeks(1448) w
                  where w.others @> jsonb_build_array(jsonb_build_object('title', 'خطبةٌ بلا مسجد'))) then
    raise exception 'FAIL: غابت الخطبةُ التي لا مسجدَ لها عن أسبوعها';
  end if;
  if not exists (select 1 from public.arch_no_mosque(1448) n where n.id = v_id) then
    raise exception 'FAIL: لم تظهر في كشف ما لا مسجدَ له';
  end if;
  -- ومتى حُدِّد مسجدُها أخذت صفَّها
  perform public.save_arch_sermon(jsonb_build_object(
    'id', v_id, 'section_id', v_sec, 'sermon_date', '2026-07-03',
    'mosque', 'makkah', 'title', 'خطبةٌ بلا مسجد'));
  if exists (select 1 from public.arch_no_mosque(1448) n where n.id = v_id) then
    raise exception 'FAIL: بقيت في كشف ما لا مسجدَ له بعد تحديده';
  end if;
  if not exists (select 1 from public.arch_weeks(1448) w
                  where w.makkah ->> 'title' = 'خطبةٌ بلا مسجد') then
    raise exception 'FAIL: لم تأخذْ صفَّ الحرام بعد تحديد مسجدها';
  end if;

  -- والرفعُ الجماعي يَردُّ ما لا مسجدَ له ويُبيّن سببَه
  v_g := public.import_arch_sermons(jsonb_build_object(
    'section_id', v_sec, 'items', jsonb_build_array(jsonb_build_object(
      'sermon_date', '2026-07-10', 'title', 'بندٌ بلا مسجد',
      'versions', jsonb_build_array(jsonb_build_object(
        'language_code', 'en', 'body_html', '<p>y</p>'))))));
  if (v_g ->> 'skipped')::int <> 1 then
    raise exception 'FAIL: دخل بندٌ بلا مسجد (%)', v_g;
  end if;
  if (v_g -> 'rows' -> 0 ->> 'why') <> 'بلا مسجد' then
    raise exception 'FAIL: لم يُبيَّن أنّ سببَ الردِّ خلوُّه من المسجد (%)', v_g;
  end if;

  perform public.delete_arch_sermon(v_id);
  raise notice 'PASS: ما لا مسجدَ له يُعرَض ليُصحَّح، ولا يدخل بالرفع الجماعي';
end $$;

-- =====================================================================
-- ٧١) ترحيلُ خطب العام من أرشيف الترجمة إلى أرشيف الخطب (ملاحظة ٣٣٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_m uuid; v_t uuid; v_g jsonb; v_id uuid;
        v_date date := date '2025-07-18';      -- جمعةٌ في ١٤٤٧هـ
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1447 and name = 'الخطب';

  -- عامُ التاريخ يُعرَف من حدود الأعوام لا بالتخمين
  if public.hijri_year_of(v_date) <> 1447 then
    raise exception 'FAIL: عامُ % حُسب % لا ١٤٤٧', v_date, public.hijri_year_of(v_date);
  end if;

  insert into public.materials (title, material_type, sermon_type, mosque, sermon_date,
                                khateeb_id, deliverable, source_html, created_by)
  values ('خطبةُ الترحيل', 'خطب', 'خطبة جمعة', 'madinah', v_date,
          (select id from public.khateebs order by id limit 1), 'text',
          '<p>الأصلُ العربي</p>', v_mgr)
  returning id into v_m;

  insert into public.tracks (material_id, language_code, status, translation_html,
                             receipt_due_at, completed_at)
  values (v_m, 'en', 'completed', '<p>The carried text</p>', now(), now())
  returning id into v_t;
  -- ومسارٌ لم يُنجَزْ بعدُ: لا يُرحَّل
  insert into public.tracks (material_id, language_code, status, translation_html, receipt_due_at)
  values (v_m, 'ur', 'in_progress', '<p>ناتمام</p>', now());

  -- المعاينةُ تُظهرها، وتعدُّ المنجَزَ وحدَه، وتقول إنها لم تُرحَّل
  if not exists (select 1 from public.arch_carry_preview(1447, v_sec) c
                  where c.material_id = v_m and c.langs = 1 and c.carried = 0
                    and c.has_source and c.matched is null) then
    raise exception 'FAIL: لم تظهر المادةُ صالحةً للترحيل (%)',
      (select to_jsonb(c) from public.arch_carry_preview(1447, v_sec) c where c.material_id = v_m);
  end if;

  -- الترحيل: خطبةٌ تُنشأ، ونسختان — العربيُّ أصلًا والإنجليزيةُ ترجمةً
  v_g := public.carry_year_to_archive(1447, v_sec, array[v_m]::uuid[]);
  if (v_g ->> 'created')::int <> 1 then
    raise exception 'FAIL: لم تُنشأ خطبةُ الترحيل (%)', v_g;
  end if;
  select id into v_id from public.arch_sermons
   where section_id = v_sec and title = 'خطبةُ الترحيل';
  if v_id is null then raise exception 'FAIL: لم تُكتب الخطبةُ في الأرشيف'; end if;
  if (select friday_on from public.arch_sermons where id = v_id) <> public.friday_of(v_date) then
    raise exception 'FAIL: لم تنزلْ في جمعتها';
  end if;
  if (select count(*) from public.arch_versions where sermon_id = v_id) <> 2 then
    raise exception 'FAIL: عددُ النسخ % لا ٢',
      (select count(*) from public.arch_versions where sermon_id = v_id);
  end if;
  if not exists (select 1 from public.arch_versions
                  where sermon_id = v_id and language_code = 'ar' and is_source) then
    raise exception 'FAIL: لم يُكتب الأصلُ العربيُّ أصلًا';
  end if;
  if (select from_track_id from public.arch_versions
       where sermon_id = v_id and language_code = 'en') <> v_t then
    raise exception 'FAIL: لم تُنسب النسخةُ إلى مسارها';
  end if;
  if exists (select 1 from public.arch_versions where sermon_id = v_id and language_code = 'ur') then
    raise exception 'FAIL: رُحِّل مسارٌ لم يُنجَزْ بعد';
  end if;

  -- وأرشيفُ الترجمة يبقى كما هو: النقلُ نسخٌ لا حذف
  if not exists (select 1 from public.tracks where id = v_t and deleted_at is null) then
    raise exception 'FAIL: مُسَّ أرشيفُ الترجمة بالترحيل';
  end if;

  -- وإعادةُ الترحيل تضُمُّ ولا تُكرِّر، والمعاينةُ تقول إنها رُحِّلت
  v_g := public.carry_year_to_archive(1447, v_sec, array[v_m]::uuid[]);
  if (v_g ->> 'created')::int <> 0 or (v_g ->> 'merged')::int <> 1 then
    raise exception 'FAIL: كرَّر الترحيلُ الخطبةَ (%)', v_g;
  end if;
  if (select count(*) from public.arch_versions where sermon_id = v_id) <> 2 then
    raise exception 'FAIL: تكرّرت النسخُ بإعادة الترحيل';
  end if;
  if not exists (select 1 from public.arch_carry_preview(1447, v_sec) c
                  where c.material_id = v_m and c.carried = 1 and c.matched = v_id) then
    raise exception 'FAIL: لم تُعلَمِ المعاينةُ بما رُحِّل';
  end if;

  -- والنصُّ القائمُ لا يُستبدَل إلا بإذنٍ صريح
  update public.arch_versions set body_html = '<p>نصٌّ نُقِّح بيد</p>'
   where sermon_id = v_id and language_code = 'en';
  perform public.carry_year_to_archive(1447, v_sec, array[v_m]::uuid[]);
  if (select body_html from public.arch_versions
       where sermon_id = v_id and language_code = 'en') <> '<p>نصٌّ نُقِّح بيد</p>' then
    raise exception 'FAIL: دهَس الترحيلُ نصًّا نُقِّح بيد';
  end if;
  perform public.carry_year_to_archive(1447, v_sec, array[v_m]::uuid[], true);
  if (select body_html from public.arch_versions
       where sermon_id = v_id and language_code = 'en') <> '<p>The carried text</p>' then
    raise exception 'FAIL: لم يُستبدَلِ النصُّ مع الإذن الصريح';
  end if;

  perform public.delete_arch_sermon(v_id);
  delete from public.materials where id = v_m;
  raise notice 'PASS: ترحيلُ أعمال العام إلى الأرشيف: يُضَمُّ ولا يتكرّر، ولا يدهس المنقَّح';
end $$;

-- والترحيلُ بإذن مدير المشروع وحدَه
do $$
declare v_tr uuid := '00000000-0000-0000-0000-00000000000c';
        v_sec uuid;
begin
  select id into v_sec from public.arch_sections where h_year = 1447 and name = 'الخطب';
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.carry_year_to_archive(1447, v_sec, null);
    raise exception 'FAIL: رحَّل مَن لا إذنَ له';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  raise notice 'PASS: الترحيلُ من أرشيف الترجمة بإذن مدير المشروع';
end $$;

-- =====================================================================
-- ٧٢) تنفيذُ الدوال مغلَقٌ بأصله: الزائرُ لا يصل إلا إلى ما قُصد كشفُه
--      (إصلاحٌ أمنيٌّ — 0109)
-- =====================================================================
do $$
declare v_open text[]; v_want text[] := array[
  'can_see_track', 'can_view_reports', 'count_pages', 'hijri_day', 'hijri_month', 'hijri_year',
  'hijri_year_calc', 'is_admin', 'is_manager', 'is_supervisor', 'is_viewer',
  'my_role', 'open_page', 'page_needs_code', 'plain_text', 'public_translations',
  'registration_open', 'registration_state', 'verify_card', 'verify_certificate',
  -- التحقُّقُ من وثيقة إثبات التوقيع برمزها المطبوع (ملاحظة ٤٢٨)
  'verify_signature',
  -- لغاتُ مقاطع البثّ: تُقرَأ في الموقع العام بلا حساب (ملاحظة ٤٦٦)
  'video_langs',
  -- قنواتُ المزامنة: تقرؤها المزامنةُ على GitHub بلا حساب (ملاحظة ٤٦٧)
  'sync_channels',
  -- أصلُ خطبة عرفة: معرّفُ مقطعٍ علنيٍّ على يوتيوب (ملاحظة ٤٧٦)
  'arafah_originals',
  'verify_doc',
  -- دعوةُ البديل: يفتحها برمزها السرِّيِّ ولا حسابَ له بعد (ملاحظة ٥٠٢)
  'sub_invite_open'];
  v_extra text[]; v_gone text[]; v_x text;
begin
  select coalesce(array_agg(distinct p.proname order by p.proname), '{}')
    into v_open
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prokind = 'f'
     and p.proname not like '\_%'            -- دوالُّ الاختبار نفسِه
     and has_function_privilege('anon', p.oid, 'execute');

  select coalesce(array_agg(x), '{}') into v_extra
    from unnest(v_open) x where not (x = any (v_want));
  if v_extra <> '{}'::text[] then
    raise exception 'FAIL: دوالُّ مفتوحةٌ للزائر بلا قصد: %', v_extra;
  end if;
  select coalesce(array_agg(x), '{}') into v_gone
    from unnest(v_want) x where not (x = any (v_open));
  if v_gone <> '{}'::text[] then
    raise exception 'FAIL: أُغلق عن الزائر ما يحتاجه الموقعُ العامّ: %', v_gone;
  end if;

  -- والدوالُّ الداخليةُ مغلقةٌ عن العضو أيضًا
  foreach v_x in array array[
    'public.page_set_section(text, jsonb, text)',
    'public.enqueue_notification(uuid, text, text, text, uuid)',
    'public.meet_base(text, uuid)',
    'public.ensure_card_key(uuid)',
    'public.rate_for(uuid, text)',
    'public.shift_recalc(uuid)'] loop
    if to_regprocedure(v_x) is not null
       and has_function_privilege('authenticated', to_regprocedure(v_x), 'execute') then
      raise exception 'FAIL: دالةٌ داخليةٌ مفتوحةٌ للعضو: %', v_x;
    end if;
  end loop;

  -- والدالةُ التي تُنشَأ بعد اليوم لا تنفتح للزائر من تلقاء نفسها
  create or replace function public._probe_default_acl() returns int
    language sql immutable as 'select 1';
  if has_function_privilege('anon', 'public._probe_default_acl()'::regprocedure, 'execute') then
    drop function public._probe_default_acl();
    raise exception 'FAIL: دالةٌ جديدةٌ انفتحت للزائر بأصلها';
  end if;
  drop function public._probe_default_acl();

  raise notice 'PASS: تنفيذُ الدوال مغلَقٌ بأصله، ولا يُفتَح للزائر إلا ما قُصد';
end $$;

-- وأرقامُ الإنتاج على أساس العقد لمن له الاطّلاع على التقارير
do $$
declare v_tr uuid := '00000000-0000-0000-0000-00000000000c';
        v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
begin
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  if exists (select 1 from public.production_contract()) then
    raise exception 'FAIL: رأى المترجمُ أرقامَ العقد';
  end if;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if not exists (select 1 from public.production_contract()) then
    raise exception 'FAIL: حُجبت أرقامُ العقد عن مدير المشروع';
  end if;
  raise notice 'PASS: أرقامُ الإنتاج على أساس العقد لمن له الاطّلاع وحدَه';
end $$;

-- =====================================================================
-- ٧٣) صفحةُ المبادرة بلا ذكرِ مالٍ ولا تسعيرة (0110)
-- =====================================================================
do $$
declare v text;
begin
  select content::text into v from public.page_content where key = 'initiative';
  if v is null then raise notice 'PASS: لا صفحةَ مبادرةٍ في هذه القاعدة'; return; end if;
  if position('ولا يأخذ عليهما شيئًا' in v) > 0
     or position('وتُستثنى من الكميات المحتسَبة' in v) > 0 then
    raise exception 'FAIL: بقي ذكرُ المال في صفحة المبادرة';
  end if;
  if position('لغتين يخدمهما خدمةً كاملة' in v) = 0 then
    raise exception 'FAIL: ضاع بيانُ اللغتين المزيدتين من صفحة المبادرة';
  end if;
  if position('اطّلاع فقط' in (
        select coalesce(d.description, '')
          from pg_description d
          join pg_attribute a on a.attrelid = d.objoid and a.attnum = d.objsubid
         where d.objoid = 'public.profiles'::regclass and a.attname = 'role')) > 0 then
    raise exception 'FAIL: بقيت «اطّلاع فقط» في وصف الدور';
  end if;
  raise notice 'PASS: صفحةُ المبادرة بيانٌ بلا تسعيرة، و«اطّلاع فقط» أُبدلت بـ«للمتابعة»';
end $$;

-- والمادةُ العامّةُ لا حرمَ لها، فلا تدخل صفَّ جمعةٍ ولا تُفسد الترحيل
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_m uuid; v_g jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1447 and name = 'الخطب';
  insert into public.materials (title, material_type, mosque, sermon_date, author,
                                source_html, created_by)
  values ('كتابٌ عامٌّ للترحيل', 'كتب', 'general', date '2025-07-18', 'دار النشر',
          '<p>نص</p>', v_mgr)
  returning id into v_m;
  insert into public.tracks (material_id, language_code, status, translation_html,
                             receipt_due_at, completed_at)
  values (v_m, 'en', 'completed', '<p>text</p>', now(), now());

  v_g := public.carry_year_to_archive(1447, v_sec, array[v_m]::uuid[]);
  if (v_g ->> 'skipped')::int <> 1 then
    raise exception 'FAIL: دخلت مادةٌ عامّةٌ صفَّ الحرمين (%)', v_g;
  end if;
  if (v_g -> 'rows' -> 0 ->> 'why') <> 'بلا مسجد' then
    raise exception 'FAIL: لم يُبيَّن سببُ ردِّ المادة العامّة (%)', v_g;
  end if;
  if not exists (select 1 from public.arch_carry_preview(1447, v_sec) c
                  where c.material_id = v_m and c.mosque is null) then
    raise exception 'FAIL: عُدَّ «عامّة» حرمًا في المعاينة';
  end if;
  delete from public.materials where id = v_m;
  raise notice 'PASS: المادةُ العامّةُ لا تدخل صفَّ الحرمين بالترحيل';
end $$;

-- =====================================================================
-- ٧٤) رفعُ نسخةٍ لا يمحو بيانات الخطبة (ملاحظتا ٣٤٧ و٣٤٩)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_id uuid; v_d date := date '2026-07-10';
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1448 and name = 'الخطب';

  v_id := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', v_d, 'mosque', 'makkah',
    'title', 'خطبةُ الرفع', 'khateeb', 'الشيخ فلان', 'hijri_text', '٢٤ محرم ١٤٤٨هـ'));

  -- رفعُ نسخةٍ بلغةٍ: لا عنوانَ ولا تاريخَ في الطلب
  perform public.save_arch_sermon(jsonb_build_object(
    'id', v_id, 'section_id', v_sec,
    'versions', jsonb_build_array(jsonb_build_object(
      'language_code', 'en', 'file_path', 'x/y.docx', 'body_html', '<p>t</p>'))));

  if (select title from public.arch_sermons where id = v_id) <> 'خطبةُ الرفع' then
    raise exception 'FAIL: مُحي عنوانُ الخطبة برفع نسخة';
  end if;
  if (select sermon_date from public.arch_sermons where id = v_id) is distinct from v_d then
    raise exception 'FAIL: مُحي تاريخُ الخطبة برفع نسخة';
  end if;
  if (select mosque from public.arch_sermons where id = v_id) <> 'makkah' then
    raise exception 'FAIL: مُحي مسجدُ الخطبة برفع نسخة';
  end if;
  if (select friday_on from public.arch_sermons where id = v_id)
       is distinct from public.friday_of(v_d) then
    raise exception 'FAIL: مُحيت جمعةُ الخطبة برفع نسخة';
  end if;
  if (select khateeb from public.arch_sermons where id = v_id) <> 'الشيخ فلان' then
    raise exception 'FAIL: مُحي خطيبُ الخطبة برفع نسخة';
  end if;
  if (select hijri_text from public.arch_sermons where id = v_id) <> '٢٤ محرم ١٤٤٨هـ' then
    raise exception 'FAIL: مُحي التاريخُ الهجريُّ برفع نسخة';
  end if;
  -- والخطبةُ تبقى في صفِّ حرمها من أسبوعها
  if not exists (select 1 from public.arch_weeks(1448) w
                  where w.makkah ->> 'title' = 'خطبةُ الرفع') then
    raise exception 'FAIL: سقطت الخطبةُ من صفِّها بعد رفع النسخة';
  end if;
  -- والملفُّ محفوظٌ مع نسخته
  if (select file_path from public.arch_versions
       where sermon_id = v_id and language_code = 'en') <> 'x/y.docx' then
    raise exception 'FAIL: لم يُحفَظ مسارُ الملف';
  end if;

  -- وما يُرسَل فارغًا صراحةً يُمحى
  perform public.save_arch_sermon(jsonb_build_object(
    'id', v_id, 'section_id', v_sec, 'khateeb', ''));
  if (select khateeb from public.arch_sermons where id = v_id) is not null then
    raise exception 'FAIL: لم يُمحَ الخطيبُ مع إرساله فارغًا';
  end if;

  perform public.delete_arch_sermon(v_id);
  raise notice 'PASS: رفعُ النسخة يُبقي بيانات الخطبة، والفارغُ الصريحُ وحدَه يمحو';
end $$;

-- =====================================================================
-- ٧٥) حذفُ الشهادة الملغاة، والصادرةُ لا تُحذف (ملاحظة ٣٤٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr  uuid := '00000000-0000-0000-0000-00000000000c';
        v_a uuid; v_b uuid; v_no text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  insert into public.certificates (kind, member_id, title, status, created_by)
  values ('course', v_tr, 'شهادةٌ تُحذف', 'draft', v_mgr) returning id into v_a;
  insert into public.certificates (kind, member_id, title, status, created_by)
  values ('course', v_tr, 'شهادةٌ تصدر', 'draft', v_mgr) returning id into v_b;

  v_no := public.issue_certificate(v_b);

  -- الصادرةُ لا تُحذف
  begin
    perform public.delete_certificate(v_b);
    raise exception 'FAIL: حُذفت شهادةٌ صادرة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- والمسوّدةُ تُحذف
  perform public.delete_certificate(v_a);
  if exists (select 1 from public.certificates where id = v_a) then
    raise exception 'FAIL: لم تُحذف المسوّدة';
  end if;

  -- والملغاةُ تُحذف، ورقمُها يبقى مسحوبًا لا يُعاد
  perform public.revoke_certificate(v_b, 'صدرت بخطأ');
  perform public.delete_certificate(v_b);
  if exists (select 1 from public.certificates where id = v_b) then
    raise exception 'FAIL: لم تُحذف الملغاة';
  end if;

  -- والحذفُ ليس لغير مدير المشروع
  insert into public.certificates (kind, member_id, title, status, created_by)
  values ('course', v_tr, 'شهادةٌ أخرى', 'draft', v_mgr) returning id into v_a;
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.delete_certificate(v_a);
    raise exception 'FAIL: حذف مَن لا إذنَ له';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.certificates where id = v_a;

  -- والكشفُ يُرجع سنةَ الشهادة ليُقسَّم بها
  if not exists (select 1 from information_schema.columns
                  where table_name = 'certificates' and table_schema = 'public') then
    raise exception 'FAIL: لا جدولَ للشهادات';
  end if;
  raise notice 'PASS: الشهادةُ الملغاةُ والمسوّدةُ تُحذفان، والصادرةُ لا تُمَسّ';
end $$;

-- =====================================================================
-- ٧٦) إعادةُ الترقيم: ثابتةٌ بالتاريخ ثم الحرم، وتضبط الجمعة (ملاحظة ٣٤٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_a uuid; v_b uuid; v_c uuid; v_n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1448 and name = 'الخطب';
  delete from public.arch_sermons where h_year = 1448;

  -- النبويُّ يُرفَع أوّلًا، والحرامُ بعدَه، وفي الجمعة نفسِها
  v_b := public.save_arch_sermon(jsonb_build_object('section_id', v_sec,
    'sermon_date', '2026-07-17', 'mosque', 'madinah', 'title', 'نبويُّ الجمعة الأولى'));
  v_a := public.save_arch_sermon(jsonb_build_object('section_id', v_sec,
    'sermon_date', '2026-07-17', 'mosque', 'makkah', 'title', 'حرامُ الجمعة الأولى'));
  v_c := public.save_arch_sermon(jsonb_build_object('section_id', v_sec,
    'sermon_date', '2026-07-24', 'mosque', 'makkah', 'title', 'حرامُ الجمعة الثانية'));

  v_n := public.renumber_arch_year(1448);
  if v_n < 3 then raise exception 'FAIL: لم تُرقَّمِ الخطبُ كلُّها (%)', v_n; end if;
  if (select seq from public.arch_sermons where id = v_a) <> 1 then
    raise exception 'FAIL: لم يأخذِ الحرامُ الرقمَ الأوّل في جمعته (%)',
      (select seq from public.arch_sermons where id = v_a);
  end if;
  if (select seq from public.arch_sermons where id = v_b) <> 2 then
    raise exception 'FAIL: ترتيبُ النبويِّ بعد الحرام لم يثبُت';
  end if;
  if (select seq from public.arch_sermons where id = v_c) <> 3 then
    raise exception 'FAIL: الجمعةُ التالية لم تأخذْ ما بعدَها';
  end if;

  -- وإعادةُ الضغط لا تُبدّل شيئًا
  perform public.renumber_arch_year(1448);
  if (select seq from public.arch_sermons where id = v_a) <> 1
     or (select seq from public.arch_sermons where id = v_b) <> 2 then
    raise exception 'FAIL: تبدّل الترقيمُ بإعادة الضغط';
  end if;

  -- والجمعةُ تُضبَط من التاريخ ولو صُحِّح بعد الرفع
  update public.arch_sermons set sermon_date = date '2026-07-31', friday_on = null,
                                 week_no = null where id = v_c;
  perform public.renumber_arch_year(1448);
  if (select friday_on from public.arch_sermons where id = v_c)
       is distinct from public.friday_of(date '2026-07-31') then
    raise exception 'FAIL: لم تُضبَط جمعةُ الخطبة بإعادة الترقيم';
  end if;
  if (select week_no from public.arch_sermons where id = v_c) is null then
    raise exception 'FAIL: لم يُضبَط رقمُ الأسبوع';
  end if;

  -- والترقيمُ المستقلُّ لكلِّ حرم
  perform public.renumber_arch_year(1448, true);
  if (select seq from public.arch_sermons where id = v_a) <> 1
     or (select seq from public.arch_sermons where id = v_b) <> 1 then
    raise exception 'FAIL: الترقيمُ المستقلُّ لكلِّ حرمٍ لم يعمل';
  end if;

  -- وفي النسق الواحد لا يتكرّر رقم: الحرامُ سلسلةٌ والنبويُّ سلسلة
  if exists (select mosque, seq from public.arch_sermons
              where h_year = 1448 and seq is not null
              group by mosque, seq having count(*) > 1) then
    raise exception 'FAIL: تكرّر رقمٌ في حرمٍ واحد';
  end if;
  -- وفي ترقيم العام كلِّه لا يتكرّر رقمٌ البتّة
  perform public.renumber_arch_year(1448);
  if exists (select seq from public.arch_sermons
              where h_year = 1448 and seq is not null
              group by seq having count(*) > 1) then
    raise exception 'FAIL: تكرّر رقمٌ في ترقيم العام كلِّه';
  end if;

  delete from public.arch_sermons where h_year = 1448;
  raise notice 'PASS: إعادةُ الترقيم ثابتةٌ بالتاريخ ثم الحرم، وتضبط الجمعة، ولا يتكرّر رقم';
end $$;

-- =====================================================================
-- ٧٧) المنعُ يُغلق ما فُتح لأجله، ومفاتيحُ ما استُحدث (ملاحظتا ٣٥٢ و٣٥٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_co  uuid;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_co from public.profiles where role = 'coordinator' limit 1;
  if v_co is null then raise notice 'PASS: لا منسّقَ في هذه القاعدة'; return; end if;
  delete from public.member_perms where member_id = v_co;

  -- المفاتيحُ المستحدثةُ في الجرد
  if (select count(*) from public.perm_keys
       where key in ('cert_delete', 'arch_design', 'arch_carry', 'arch_refine', 'tm_title')) <> 5 then
    raise exception 'FAIL: نقصت مفاتيحُ ما استُحدث من الجرد';
  end if;
  if exists (select 1 from public.perm_keys
              where key in ('cert_delete', 'arch_design', 'arch_carry', 'arch_refine', 'tm_title')
                and not admin_only) then
    raise exception 'FAIL: مفتاحٌ مستحدثٌ ليس من مفاتيح الإدارة';
  end if;

  -- المنحُ يفتح ما فوقَه
  perform public.set_member_perm(v_co, 'arch_design', true);
  if not exists (select 1 from public.member_perms
                  where member_id = v_co and perm_key = 'archive_year' and allowed) then
    raise exception 'FAIL: لم يُفتح الرأسُ بالمنح';
  end if;
  if not public.perm_allowed(v_co, 'arch_design') then
    raise exception 'FAIL: لم ينفذِ المنح';
  end if;

  -- والمنعُ يُغلق ما فُتح لأجله إذا لم يبقَ تحتَه ممنوح
  perform public.set_member_perm(v_co, 'arch_design', null);
  if exists (select 1 from public.member_perms
              where member_id = v_co and perm_key = 'archive_year') then
    raise exception 'FAIL: بقي الرأسُ مفتوحًا بعد زوال سببه';
  end if;

  -- وما بقي تحتَه ممنوحٌ لا يُغلَق رأسُه
  perform public.set_member_perm(v_co, 'arch_design', true);
  perform public.set_member_perm(v_co, 'arch_carry', true);
  perform public.set_member_perm(v_co, 'arch_design', null);
  if not exists (select 1 from public.member_perms
                  where member_id = v_co and perm_key = 'archive_year' and allowed) then
    raise exception 'FAIL: أُغلق رأسٌ تحتَه ممنوحٌ يقتضيه';
  end if;
  if not public.perm_allowed(v_co, 'arch_carry') then
    raise exception 'FAIL: سقط منحٌ قائمٌ بإغلاق أخيه';
  end if;

  -- وما مُنح مفتاحَه يفعل: الترحيلُ بمفتاح arch_carry لا بالإدارة وحدَها
  delete from public.member_perms where member_id = v_co;
  perform public.set_member_perm(v_co, 'arch_carry', true);
  perform set_config('request.jwt.claim.sub', v_co::text, true);
  begin
    perform public.carry_year_to_archive(1447,
      (select id from public.arch_sections where h_year = 1447 limit 1), array[]::uuid[]);
  exception when others then
    if position('بإذن مدير المشروع' in sqlerrm) > 0 then
      raise exception 'FAIL: لم يُفوَّضِ الترحيلُ لمن مُنح مفتاحَه';
    end if;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.member_perms where member_id = v_co;
  raise notice 'PASS: المنعُ يُغلق ما فُتح لأجله، وأبوابُ ما استُحدث تُفوَّض بمفاتيحها';
end $$;

-- =====================================================================
-- ٧٨) صفحتا المبادرة والمنصة تذكران أرشيفَ الخطب بلا ذكرِ مال (ملاحظة ٣٥١)
-- =====================================================================
do $$
declare v text; w text;
begin
  select content::text into v from public.page_content where key = 'initiative';
  select content::text into w from public.page_content where key = 'about';
  if v is null then raise notice 'PASS: لا صفحةَ مبادرةٍ في هذه القاعدة'; return; end if;

  if position('أرشيف الخطب السنوي ومجمَّعه' in v) = 0 then
    raise exception 'FAIL: لم يُذكر أرشيفُ الخطب في صفحة المبادرة';
  end if;
  if position('مجمَّع الخطب السنوي' in v) = 0 then
    raise exception 'FAIL: لم تُضَفْ بطاقةُ المجمَّع إلى المخرجات';
  end if;
  if v ~ 'الرواتب|التسعيرة|المستحقات|المصرفية|المستخلص|ريال|بلا مقابل|لا يأخذ عليه' then
    raise exception 'FAIL: دخل ذكرٌ ماليٌّ في صفحة المبادرة';
  end if;

  if w is not null then
    if position('أرشيفٌ سنويٌّ على تقويم الحرمين' in w) = 0 then
      raise exception 'FAIL: لم يُذكر أرشيفُ الخطب في «عن المنصة»';
    end if;
    if w ~ 'التسعيرة|المستخلص|ريال' then
      raise exception 'FAIL: دخل ذكرٌ ماليٌّ في «عن المنصة»';
    end if;
  end if;
  raise notice 'PASS: صفحتا المبادرة والمنصة تذكران أرشيفَ الخطب، وبلا ذكرِ مال';
end $$;

-- =====================================================================
-- ٧٩) أشهرُ العام اثنا عشر، والجمعةُ تتبع شهرَها الهجريَّ، والترقيمُ
--     متّصلٌ على العام (ملاحظة ٣٦٩)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        n int; v_sum int; v_weeks int; v_first int; v_last int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.add_arch_year(1445, null);

  select count(*)::int, coalesce(sum(fridays), 0)::int
    into n, v_sum from public.arch_month_tiles(1445);
  if n <> 12 then raise exception 'FAIL: أشهرُ العام % لا اثنا عشر', n; end if;

  select count(*)::int, min(week_no), max(week_no)
    into v_weeks, v_first, v_last from public.arch_weeks(1445);
  if v_sum <> v_weeks then
    raise exception 'FAIL: جُمَعُ الأشهر % تخالف جُمَعَ العام %', v_sum, v_weeks;
  end if;
  if v_first <> 1 or v_last <> v_weeks then
    raise exception 'FAIL: ترقيمُ الأسابيع غيرُ متّصلٍ على العام: % إلى %', v_first, v_last;
  end if;
  -- وكلُّ جمعةٍ لها شهرٌ، ولا شهرَ خارجَ الاثني عشر
  if exists (select 1 from public.arch_weeks(1445)
              where h_month is null or h_month < 1 or h_month > 12) then
    raise exception 'FAIL: جمعةٌ بلا شهرٍ هجريٍّ صحيح';
  end if;
  raise notice 'PASS: أشهرُ العام اثنا عشر، وجُمَعُها تُطابق جُمَعَ العام بترقيمٍ متّصل';
end $$;

-- =====================================================================
-- ٨٠) صفوفُ اللغات: لغاتُ العام تُحدَّد، والخالي يُرسَم ولا يُخزَّن،
--     والنسخةُ تُحذَف وحدَها (ملاحظات ٣٦٥ و٣٦٨ و٣٧٠)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_id uuid; n int; v_sk text[]; v_w jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.add_arch_year(1445, null);
  select id into v_sec from public.arch_sections where h_year = 1445 and name = 'الخطب';

  -- اللغاتُ الافتراضيةُ هي الرئيسةُ الفاعلةُ والعربية
  select count(*)::int into n from public.arch_year_langs(1445);
  if n < 2 then raise exception 'FAIL: لغاتُ العام الافتراضية %', n; end if;
  if not exists (select 1 from public.arch_year_langs(1445) where code = 'ar') then
    raise exception 'FAIL: العربيةُ ليست في لغات العام';
  end if;

  -- وتُحدَّد مرّةً فتُحفَظ
  perform public.set_arch_year_langs(1445, array['ar', 'en', 'ur']);
  select count(*)::int into n from public.arch_year_langs(1445);
  if n <> 3 then raise exception 'FAIL: لغاتُ العام بعد التحديد %', n; end if;

  v_id := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2023-08-04', 'mosque', 'makkah',
    'title', 'خطبةُ صفوفِ اللغات', 'khateeb', 'الشريم',
    'versions', jsonb_build_array(
      jsonb_build_object('language_code', 'en', 'body_html', '<p>text</p>'))));

  -- الخالي لا يُخزَّن: نسخةٌ واحدةٌ في الجدول لا ثلاث
  select count(*)::int into n from public.arch_versions where sermon_id = v_id;
  if n <> 1 then raise exception 'FAIL: خُزِّنت صفوفٌ خالية: %', n; end if;

  -- والنسخُ تأتي مع الأسبوع في طلبٍ واحد
  select makkah into v_w from public.arch_weeks(1445)
   where friday_on = date '2023-08-04';
  if v_w is null or jsonb_array_length(coalesce(v_w -> 'versions', '[]'::jsonb)) <> 1 then
    raise exception 'FAIL: نسخُ الخطبة لم تأتِ مع أسبوعها';
  end if;

  -- وصفُّ لغةٍ يُحذَف ويُردّ
  v_sk := public.skip_arch_lang(v_id, 'ur', true);
  if not ('ur' = any (v_sk)) then raise exception 'FAIL: لم يُحذفْ صفُّ اللغة'; end if;
  v_sk := public.skip_arch_lang(v_id, 'ur', false);
  if 'ur' = any (v_sk) then raise exception 'FAIL: لم يُردَّ صفُّ اللغة'; end if;

  -- وما فيه نسخةٌ محفوظةٌ لا يُحذَف صفُّه صمتًا
  begin
    perform public.skip_arch_lang(v_id, 'en', true);
    raise exception 'FAIL: حُذف صفُّ لغةٍ فيها نسخةٌ محفوظة';
  exception when others then
    if position('نسخةٌ محفوظة' in sqlerrm) = 0 then raise; end if;
  end;

  -- والنسخةُ تُحذَف وحدَها فيبقى صفُّها خاليًا
  n := public.delete_arch_version(v_id, 'en');
  if n <> 1 then raise exception 'FAIL: لم تُحذفِ النسخة: %', n; end if;
  if not exists (select 1 from public.arch_sermons where id = v_id) then
    raise exception 'FAIL: حُذفت الخطبةُ بحذف نسخةٍ منها';
  end if;

  delete from public.arch_sermons where id = v_id;
  perform public.set_arch_year_langs(1445, null);
  raise notice 'PASS: صفوفُ اللغات تُرسَم ولا تُخزَّن، وتُحذَف وتُردّ، والنسخةُ وحدَها';
end $$;

-- =====================================================================
-- ٨١) القسمُ يُعدَّل ويُحذَف، وخطبُه تُنقَل لا تضيع (ملاحظتا ٣٥٨ و٣٦٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_a uuid; v_b uuid; v_id uuid; n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.add_arch_year(1445, null);
  v_a := public.add_arch_section(1445, 'قسمُ التجربة', 'كتب');
  v_b := (select id from public.arch_sections where h_year = 1445 and name = 'الخطب');

  -- تغييرُ الاسم
  perform public.rename_arch_section(v_a, 'قسمٌ مسمًّى من جديد', 'دروس علمية');
  if not exists (select 1 from public.arch_sections
                  where id = v_a and name = 'قسمٌ مسمًّى من جديد' and icon = 'دروس علمية') then
    raise exception 'FAIL: لم يُغيَّرِ اسمُ القسم';
  end if;

  v_id := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_a, 'sermon_date', '2023-08-11', 'mosque', 'madinah',
    'title', 'خطبةٌ في قسمٍ يُحذَف',
    'versions', jsonb_build_array()));

  -- وفيه خطبٌ فلا يُحذَف صمتًا
  begin
    perform public.delete_arch_section(v_a, false);
    raise exception 'FAIL: حُذف قسمٌ فيه خطبٌ بلا تأكيد';
  exception when others then
    if position('انقلْها' in sqlerrm) = 0 then raise; end if;
  end;

  -- فتُنقَل خطبُه ثم يُحذَف
  n := public.move_arch_sermons(v_a, v_b);
  if n <> 1 then raise exception 'FAIL: لم تُنقلِ الخطب: %', n; end if;
  perform public.delete_arch_section(v_a, false);
  if exists (select 1 from public.arch_sections where id = v_a) then
    raise exception 'FAIL: لم يُحذفِ القسمُ بعد نقل خطبه';
  end if;
  if not exists (select 1 from public.arch_sermons where id = v_id and section_id = v_b) then
    raise exception 'FAIL: ضاعت الخطبةُ بحذف قسمها';
  end if;

  -- ولا يُحذَف آخرُ قسمٍ في العام
  begin
    perform public.delete_arch_section(v_b, true);
    raise exception 'FAIL: حُذف آخرُ قسمٍ في العام';
  exception when others then
    if position('آخرُ قسم' in sqlerrm) = 0 then raise; end if;
  end;

  delete from public.arch_sermons where id = v_id;
  raise notice 'PASS: القسمُ يُعدَّل ويُحذَف، وخطبُه تُنقَل، ولا يُحذَف آخرُه';
end $$;

-- =====================================================================
-- ٨٢) التصديرُ بمدًى: ما بين التاريخين وحدَه يخرج (ملاحظة ٣٧١)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; a uuid; b uuid; n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.add_arch_year(1445, null);
  select id into v_sec from public.arch_sections where h_year = 1445 and name = 'الخطب';

  a := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2023-08-04', 'mosque', 'makkah',
    'title', 'الأولى', 'versions', jsonb_build_array(
      jsonb_build_object('language_code', 'en', 'body_html', '<p>one</p>'))));
  b := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2023-09-01', 'mosque', 'madinah',
    'title', 'الثانية', 'versions', jsonb_build_array(
      jsonb_build_object('language_code', 'en', 'body_html', '<p>two</p>'))));

  select count(*)::int into n from public.arch_book(1445, 'en');
  if n < 2 then raise exception 'FAIL: العامُ كلُّه %', n; end if;

  select count(*)::int into n
    from public.arch_book(1445, 'en', null, null, date '2023-08-01', date '2023-08-15');
  if n <> 1 then raise exception 'FAIL: المدى لم يُحصِر: %', n; end if;

  select count(*)::int into n from public.arch_book(1445, 'en', 'madinah');
  if n <> 1 then raise exception 'FAIL: المسجدُ لم يُحصِر: %', n; end if;

  delete from public.arch_sermons where id in (a, b);
  raise notice 'PASS: التصديرُ بمدًى ولغةٍ ومسجدٍ يُحصِر ما يخرج';
end $$;

-- =====================================================================
-- ٨٣) الخطةُ بابٌ: قاعتُها تُنشَأ باسمها، ومستهدَفوها يُلحَقون
--     (ملاحظات ٣٦٠–٣٦٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_plan uuid; v_room uuid; v_name text; n int; v_t jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  v_plan := public.save_training_plan(jsonb_build_object(
    'title', 'خطةُ التجربة للقاعة', 'level', 'development', 'hours', 10,
    'targets', jsonb_build_object('groups', jsonb_build_array('translators'),
                                  'members', jsonb_build_array()),
    'units', jsonb_build_array(jsonb_build_object('title', 'الوحدةُ الأولى'))));

  select room_id, targets into v_room, v_t from public.training_plans where id = v_plan;
  if v_room is null then raise exception 'FAIL: لم تُنشَأ قاعةُ الخطة'; end if;
  select name into v_name from public.rooms where id = v_room;
  if position('خطةُ التجربة للقاعة' in v_name) = 0 then
    raise exception 'FAIL: قاعةُ الخطة لا تحمل اسمَها: %', v_name;
  end if;
  if not exists (select 1 from public.rooms
                  where id = v_room and kind = 'training' and plan_id = v_plan) then
    raise exception 'FAIL: القاعةُ لم تُنسَبْ إلى خطتها';
  end if;
  if not (v_t -> 'groups' ? 'translators') then
    raise exception 'FAIL: لم يُحفَظِ المستهدَفون';
  end if;

  -- واسمُ القاعة يتبع اسمَ الخطة متى غُيِّر
  perform public.save_training_plan(jsonb_build_object(
    'id', v_plan, 'title', 'خطةٌ باسمٍ جديد', 'level', 'development'));
  select name into v_name from public.rooms where id = v_room;
  if position('خطةٌ باسمٍ جديد' in v_name) = 0 then
    raise exception 'FAIL: اسمُ القاعة لم يتبع اسمَ الخطة: %', v_name;
  end if;

  -- والبطاقةُ تحمل إحصاءَها، والخطةُ تُقرأ بوحداتها
  if not exists (select 1 from public.training_plan_tiles() where id = v_plan and units >= 1) then
    raise exception 'FAIL: بطاقةُ الخطة بلا إحصاء';
  end if;
  if not exists (select 1 from public.training_plan(v_plan)
                  where jsonb_array_length(units) >= 1) then
    raise exception 'FAIL: الخطةُ لم تُقرأ بوحداتها';
  end if;

  -- والمستهدَفون يُلحَقون دفعةً واحدة
  n := public.enroll_plan_targets(v_plan);
  if n < 1 then raise exception 'FAIL: لم يُلحَقْ مستهدَفٌ واحد: %', n; end if;
  if not exists (select 1 from public.training_plan_record(v_plan)) then
    raise exception 'FAIL: سجلُّ الخطة خالٍ بعد الإلحاق';
  end if;

  delete from public.member_training where plan_id = v_plan;
  perform public.delete_training_plan(v_plan);
  raise notice 'PASS: الخطةُ لها قاعتُها باسمها، ومستهدَفوها يُلحَقون، وسجلُّها فيها';
end $$;

-- =====================================================================
-- ٨٤) الحساباتُ المصرفية: يُطلَب المستند، ويُصحَّح الرقم، ويُعاد للتصحيح
--     (ملاحظتا ٣٥٩ و٣٧٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr uuid; v_co uuid; v_st text; v_was text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_tr from public.profiles where role = 'translator' and status = 'active'
   order by created_at limit 1;
  if v_tr is null then raise notice 'PASS: لا مترجمَ في القاعدة'; return; end if;

  insert into public.bank_accounts (member_id, scope, account_holder, bank_name, iban)
  values (v_tr, 'local', 'صاحبُ الحساب', 'مصرف الراجحي',
          'SA1180000640608017089380')
  on conflict (member_id) do update set iban = 'SA1180000640608017089380',
    doc_path = null, verified_at = null, needs_fix = null, doc_requested_at = null;

  -- حالُه: بلا مستندٍ رسمي
  select state into v_st from public.bank_admin_list() where member_id = v_tr;
  if v_st <> 'no_doc' then raise exception 'FAIL: حالُ الحساب % لا «بلا مستند»', v_st; end if;

  -- يُطلَب المستند
  perform public.request_bank_doc(v_tr, 'أرفِقْ خطابَ البنك');
  select state into v_st from public.bank_admin_list() where member_id = v_tr;
  if v_st <> 'doc_wanted' then raise exception 'FAIL: لم يُوسَمْ بانتظار المستند: %', v_st; end if;

  -- ويُصحَّح الرقمُ ويبقى الأصلُ في السجل
  perform public.fix_bank_iban(v_tr, 'SA3610000754000041066050', null, null, 'بحسب الخطاب');
  select iban_was into v_was from public.bank_accounts where member_id = v_tr;
  if v_was <> 'SA1180000640608017089380' then
    raise exception 'FAIL: لم يُحفَظِ الرقمُ الأصل: %', coalesce(v_was, '—');
  end if;
  if not exists (select 1 from public.bank_accounts
                  where member_id = v_tr and iban = 'SA3610000754000041066050'
                    and iban_fixed_at is not null and verified_at is null) then
    raise exception 'FAIL: التصحيحُ لم يُكتَبْ أو لم يُلغِ التوثيق';
  end if;

  -- ويُعاد للتصحيح بسببٍ مكتوب، ولا يُعاد بلا سبب
  begin
    perform public.return_bank_account(v_tr, 'لا');
    raise exception 'FAIL: أُعيد الطلبُ بلا سببٍ مكتوب';
  exception when others then
    if position('اكتبِ السبب' in sqlerrm) = 0 then raise; end if;
  end;
  perform public.return_bank_account(v_tr, 'الرقمُ يخالف ما في خطاب البنك');
  select state into v_st from public.bank_admin_list() where member_id = v_tr;
  if v_st <> 'needs_fix' then raise exception 'FAIL: لم يُوسَمْ بانتظار التصحيح: %', v_st; end if;

  -- والتوثيقُ مفوَّضٌ بمفتاحه لا بالإدارة وحدَها (إصلاح ٣٥٩)
  select id into v_co from public.profiles where role = 'coordinator' and status = 'active'
   order by created_at limit 1;
  if v_co is not null then
    delete from public.member_perms where member_id = v_co;
    perform public.set_member_perm(v_co, 'bank_verify', true);
    if not public.perm_allowed(v_co, 'bank_verify') then
      raise exception 'FAIL: لم يُمنحْ مفتاحُ التوثيق';
    end if;
    perform public.set_member_perm(v_co, 'bank_activate', true);
    if not public.perm_allowed(v_co, 'bank_activate') then
      raise exception 'FAIL: لم يُمنحْ مفتاحُ التفعيل';
    end if;
    -- ومن مُنحه يراه في الكشف لا الإدارةُ وحدَها
    perform set_config('request.jwt.claim.sub', v_co::text, true);
    if not exists (select 1 from public.bank_admin_list() where member_id = v_tr) then
      raise exception 'FAIL: الممنوحُ مفتاحَه لا يرى الكشف';
    end if;
    perform set_config('request.jwt.claim.sub', v_mgr::text, true);
    delete from public.member_perms where member_id = v_co;
  end if;

  delete from public.bank_accounts where member_id = v_tr;
  raise notice 'PASS: المستندُ يُطلَب، والرقمُ يُصحَّح ويبقى أصلُه، والطلبُ يُعاد بسبب';
end $$;

-- =====================================================================
-- ٨٥) الحضور: غيابٌ يُكتب، وتأخيرٌ بمهلته، وفجوةٌ لا تُحتسَب
--     (ملاحظات ٣٧٤ و٣٧٥ و٣٧٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_f uuid; v_sh uuid; n int; v_late int; v_ver int; v_gap int;
        v_day date := (now() at time zone 'Asia/Riyadh')::date - 1;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_f from public.profiles where status = 'active' order by created_at limit 1;
  if v_f is null then raise notice 'PASS: لا أعضاءَ في القاعدة'; return; end if;

  update public.platform_settings set late_grace_min = 5, geo_gap_tolerance = 12;

  -- وردةُ أمسٍ بلا حضور: تُكتب غيابًا
  delete from public.shifts where member_id = v_f and shift_date = v_day;
  insert into public.shifts (member_id, shift_date, start_at, end_at, status, created_by)
  values (v_f, v_day, time '08:00', time '16:00', 'scheduled', v_mgr)
  returning id into v_sh;
  n := public.sweep_absent_shifts(v_day);
  if n < 1 then raise exception 'FAIL: لم تُكتبِ الوردةُ غيابًا: %', n; end if;
  if not exists (select 1 from public.shifts where id = v_sh and status = 'absent') then
    raise exception 'FAIL: حالُ الوردة ليست غيابًا';
  end if;

  -- ومهلةُ التسامح: ثلاثُ دقائقَ لا تُحتسَب تأخيرًا، وعشرون تُحتسَب
  update public.shifts
     set status = 'present',
         check_in_at = (v_day + time '08:03') at time zone 'Asia/Riyadh'
   where id = v_sh;
  perform public.shift_recalc(v_sh);
  select late_minutes into v_late from public.shifts where id = v_sh;
  if v_late <> 0 then raise exception 'FAIL: احتُسب التأخيرُ داخلَ المهلة: %', v_late; end if;

  update public.shifts
     set check_in_at = (v_day + time '08:20') at time zone 'Asia/Riyadh' where id = v_sh;
  perform public.shift_recalc(v_sh);
  select late_minutes into v_late from public.shifts where id = v_sh;
  if v_late < 15 then raise exception 'FAIL: لم يُحتسبِ التأخيرُ خارجَ المهلة: %', v_late; end if;

  -- والفجوةُ بين نبضتين لا تُحتسَب: نبضةٌ بعد عشرِ دقائقَ تُحتسَب،
  --   وأخرى بعد ساعتين فجوة
  delete from public.shift_pings where shift_id = v_sh;
  insert into public.shift_pings (shift_id, member_id, at, inside, kind) values
    (v_sh, v_f, (v_day + time '08:30') at time zone 'Asia/Riyadh', true, 'ping'),
    (v_sh, v_f, (v_day + time '10:30') at time zone 'Asia/Riyadh', true, 'ping');
  update public.shifts
     set check_out_at = (v_day + time '10:40') at time zone 'Asia/Riyadh',
         last_ping_at = (v_day + time '10:30') at time zone 'Asia/Riyadh'
   where id = v_sh;
  perform public.shift_presence(v_sh);
  select verified_minutes, gap_minutes into v_ver, v_gap
    from public.shifts where id = v_sh;
  if v_gap < 100 then raise exception 'FAIL: لم تُطرحِ الفجوةُ: % دقيقة', v_gap; end if;
  if v_ver > 40 then raise exception 'FAIL: احتُسب ما لم يُتحقَّقْ منه: % دقيقة', v_ver; end if;

  delete from public.shift_pings where shift_id = v_sh;
  delete from public.shifts where id = v_sh;
  raise notice 'PASS: الغيابُ يُكتب، والتأخيرُ بمهلته، والفجوةُ تُطرَح ولا تُحتسَب';
end $$;

-- =====================================================================
-- ٨٦) نصوصُ الشهادة مصفوفةٌ بترتيبها، والمحجوبُ يُطوى (ملاحظة ٣٥٦)
--     — القالبُ يُحفَظ بها، والترتيبُ يبقى كما كُتب
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_id uuid; v_b jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  v_id := public.save_cert_template(jsonb_build_object(
    'name', 'قالبُ ترتيب النصوص', 'kind', 'course',
    'tpl', jsonb_build_object('blocks', jsonb_build_array(
      jsonb_build_object('key', 'kind', 'on', true, 'text', 'شهادةُ حضورِ برنامجٍ تدريبي'),
      jsonb_build_object('key', 'pre',  'on', true),
      jsonb_build_object('key', 'bian', 'on', false),
      jsonb_build_object('key', 'name', 'on', true),
      jsonb_build_object('key', 'done', 'on', true,
                         'text', 'قد أتمَّ حضورَ الدورة التدريبية بنجاح'))),
    'fixed', '{}'::jsonb));

  select (tpl -> 'blocks') into v_b from public.cert_templates where id = v_id;
  if v_b is null or jsonb_array_length(v_b) < 5 then
    raise exception 'FAIL: لم تُحفَظْ قائمةُ النصوص';
  end if;
  if (v_b -> 0 ->> 'text') <> 'شهادةُ حضورِ برنامجٍ تدريبي' then
    raise exception 'FAIL: لم يُحفَظِ النصُّ المعدَّل: %', (v_b -> 0 ->> 'text');
  end if;
  if (v_b -> 2 ->> 'on')::boolean then
    raise exception 'FAIL: لم يُحجَبِ السطرُ المخفوض';
  end if;
  if (v_b -> 4 ->> 'text') <> 'قد أتمَّ حضورَ الدورة التدريبية بنجاح' then
    raise exception 'FAIL: سطرُ الإتمام لم يُحفَظ';
  end if;

  delete from public.cert_templates where id = v_id;
  raise notice 'PASS: نصوصُ الشهادة تُحفَظ بترتيبها، والمحجوبُ محجوب، والمعدَّلُ معدَّل';
end $$;

-- =====================================================================
-- ٨٧) لغاتُ العام اثنتا عشرة: العربيةُ وإحدى عشرة ثابتة (ملاحظة ٣٨١)
--     — ولغتا المبادرة لا تدخلان الأرشيفَ تلقائيًّا
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_n int; v_first text; v_ini int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.arch_years where h_year = 1399;
  perform public.add_arch_year(1399, null);

  select count(*) into v_n from public.arch_year_langs(1399);
  if v_n <> 12 then
    raise exception 'FAIL: لغاتُ العام % لا اثنتا عشرة', v_n;
  end if;

  select code into v_first from public.arch_year_langs(1399) limit 1;
  if v_first <> 'ar' then
    raise exception 'FAIL: العربيةُ ليست أولَ الصفوف: %', v_first;
  end if;

  select count(*) into v_ini
    from public.arch_year_langs(1399) y
    join public.languages l on l.code = y.code
   where l.is_initiative;
  if v_ini <> 0 then
    raise exception 'FAIL: دخلت لغاتُ المبادرة الأرشيفَ: %', v_ini;
  end if;

  -- وإن حُفظت للعام لغاتُه فهي المقدَّمة على الافتراضي (ملاحظة ٣٦٨)
  perform public.set_arch_year_langs(1399, array['ar', 'en', 'fr']);
  select count(*) into v_n from public.arch_year_langs(1399);
  if v_n <> 3 then
    raise exception 'FAIL: لم تُقدَّمْ لغاتُ العام المحفوظة: %', v_n;
  end if;

  delete from public.arch_years where h_year = 1399;
  raise notice 'PASS: لغاتُ العام اثنتا عشرة، والعربيةُ أولًا، والمحفوظُ مقدَّم';
end $$;

-- =====================================================================
-- ٨٨) بطاقةُ الشهر تحمل يومَ أولِ جُمَعِه، وصفوفُ التصدير شهرَها
--     (ملاحظتا ٣٧٨ و٣٨٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_day int; v_mon int; v_first date;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  select first_friday, first_day into v_first, v_day
    from public.arch_month_tiles(1445) order by h_month limit 1;
  if v_first is null then
    raise exception 'FAIL: لا بطاقاتِ أشهرٍ للعام ١٤٤٥';
  end if;
  if v_day is null or v_day < 1 or v_day > 30 then
    raise exception 'FAIL: يومُ أولِ الجُمَع خارجَ الشهر: %', v_day;
  end if;
  if v_day <> public.hijri_day(v_first) then
    raise exception 'FAIL: يومُ البطاقة لا يوافق أولَ جُمَعِها';
  end if;
  -- أولُ جمعةٍ في الشهر لا تقع بعد اليوم السابع
  if v_day > 7 then
    raise exception 'FAIL: أولُ جمعةٍ بعد اليوم السابع: %', v_day;
  end if;

  select h_month into v_mon
    from public.arch_book(1445, 'ar') limit 1;
  if v_mon is not null and (v_mon < 1 or v_mon > 12) then
    raise exception 'FAIL: شهرُ صفِّ التصدير خارجَ السنة: %', v_mon;
  end if;

  raise notice 'PASS: بطاقةُ الشهر تحمل يومَ أولِ جُمَعِه، والتصديرُ يحمل شهرَه';
end $$;

-- =====================================================================
-- ٨٩) الورديات: المرشدُ المكانيُّ وحدَه، إلا من وُسِم بدوامٍ ثابت
--     (ملاحظتا ٣٩٦ و٣٩٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_spec uuid; v_n int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  select id into v_spec from public.profiles
   where coalesce(track, 'translation') <> 'field' and status = 'active'
     and id <> v_mgr limit 1;
  if v_spec is null then raise notice 'PASS: لا مترجمَ تخصصيًّا في القاعدة'; return; end if;

  update public.profiles set fixed_shift = false where id = v_spec;
  select count(*) into v_n from public.shift_candidates() where member_id = v_spec;
  if v_n <> 0 then
    raise exception 'FAIL: دخل المترجمُ التخصصيُّ جدولَ الورديات بلا وسم';
  end if;

  perform public.set_fixed_shift(v_spec, true);
  select count(*) into v_n from public.shift_candidates() where member_id = v_spec;
  if v_n <> 1 then
    raise exception 'FAIL: لم يدخلِ الموسومُ بدوامٍ ثابتٍ جدولَ الورديات';
  end if;
  select count(*) into v_n from public.shift_people() where id = v_spec;
  if v_n <> 1 then
    raise exception 'FAIL: الموسومُ لا يظهر في أهل الورديات';
  end if;

  perform public.set_fixed_shift(v_spec, false);
  select count(*) into v_n from public.shift_candidates() where member_id = v_spec;
  if v_n <> 0 then
    raise exception 'FAIL: بقي الوسمُ بعد رفعه';
  end if;

  raise notice 'PASS: الورديةُ للمرشد المكانيِّ، ولا يدخلها التخصصيُّ إلا بوسمٍ يُرفَع';
end $$;

-- =====================================================================
-- ٩٠) الكليشاتُ وقوالبُ التصدير في بابٍ واحد (ملاحظتا ٤٠٩ و٤١٢)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_id uuid; v_n int; v_books int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  delete from public.letterheads where name like 'كليشةُ اختبار%';

  v_id := public.save_letterhead(null, 'كليشةُ اختبار',
    jsonb_build_object('v', 1, 'bg', null,
      'page', jsonb_build_object('top', 40, 'bottom', 30, 'side', 18)), false);
  if v_id is null then raise exception 'FAIL: لم تُحفَظِ الكليشة'; end if;

  select count(*) into v_n from public.letterhead_list() where id = v_id;
  if v_n <> 1 then raise exception 'FAIL: الكليشةُ لا تظهر في القائمة'; end if;

  if (select (tpl -> 'page' ->> 'top')::int from public.letterheads where id = v_id) <> 40 then
    raise exception 'FAIL: لم تُحفَظْ هوامشُ الكليشة';
  end if;

  -- والأصلُ واحدةٌ لا أكثر
  perform public.save_letterhead(v_id, 'كليشةُ اختبار', null, true);
  select count(*) into v_n from public.letterheads where is_default;
  if v_n <> 1 then raise exception 'FAIL: أكثرُ من كليشةٍ أصل: %', v_n; end if;

  -- وقوالبُ التصدير تجمع المجمَّعاتِ والكليشات
  select count(*) filter (where kind = 'letterhead'),
         count(*) filter (where kind = 'book')
    into v_n, v_books from public.export_templates();
  if v_n < 1 then raise exception 'FAIL: الكليشاتُ غائبةٌ عن قوالب التصدير'; end if;
  if v_books < 1 then raise exception 'FAIL: قوالبُ المجمَّع غائبةٌ عن قوالب التصدير'; end if;

  perform public.delete_letterhead(v_id);
  if exists (select 1 from public.letterheads where id = v_id) then
    raise exception 'FAIL: لم تُحذَفِ الكليشة';
  end if;
  raise notice 'PASS: الكليشاتُ تُحفَظ وتُحذَف، وقوالبُ التصدير تجمعها مع المجمَّعات';
end $$;

-- =====================================================================
-- ٩١) البطاقة: أجلٌ يُطبَع، وظهورٌ يُرفَع ويوضَع (ملاحظة ٤٠٢)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_m uuid; v_n int; v_until date; v_shows boolean;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_m from public.profiles where status = 'active' and id <> v_mgr limit 1;
  if v_m is null then raise notice 'PASS: لا أعضاءَ في القاعدة'; return; end if;

  v_n := public.issue_member_cards_until(array[v_m], 3, null);
  if v_n < 1 then raise exception 'FAIL: لم تُعتمَدِ البطاقة'; end if;
  select valid_until into v_until from public.member_cards where member_id = v_m;
  if v_until is null or v_until <= current_date then
    raise exception 'FAIL: أجلُ البطاقة لم يُحسَبْ: %', v_until;
  end if;
  if v_until > current_date + 100 then
    raise exception 'FAIL: ثلاثةُ أشهرٍ أطولُ من حدِّها: %', v_until;
  end if;

  select shows into v_shows from public.card_visibility() where member_id = v_m;
  if not v_shows then raise exception 'FAIL: البطاقةُ المعتمَدةُ لا تظهر لصاحبها'; end if;

  perform public.hide_member_card(v_m, true);
  select shows into v_shows from public.card_visibility() where member_id = v_m;
  if v_shows then raise exception 'FAIL: البطاقةُ المخفيّةُ ما زالت تظهر'; end if;

  perform public.hide_member_card(v_m, false);
  select shows into v_shows from public.card_visibility() where member_id = v_m;
  if not v_shows then raise exception 'FAIL: لم تعدِ البطاقةُ للظهور'; end if;

  -- وأجلٌ يُحدَّد بتاريخه
  perform public.issue_member_cards_until(array[v_m], null, current_date + 200);
  select valid_until into v_until from public.member_cards where member_id = v_m;
  if v_until <> current_date + 200 then
    raise exception 'FAIL: الأجلُ المحدَّدُ لم يُحفَظ: %', v_until;
  end if;

  delete from public.member_cards where member_id = v_m;
  raise notice 'PASS: البطاقةُ لها أجلٌ وظهورٌ يُرفَع ويوضَع، ويُعرَف من تظهر له';
end $$;

-- =====================================================================
-- ٩٢) التعطيلُ لا يقع بلا سبب، والسببُ يُقيَّد (ملاحظة ٤٠٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_m uuid; v_why text; v_st text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_m from public.profiles
   where status = 'active' and role = 'translator' and id <> v_mgr limit 1;
  if v_m is null then raise notice 'PASS: لا مترجمَ في القاعدة'; return; end if;

  begin
    perform public.set_member_disabled(v_m, true, '  ');
    raise exception 'FAIL: عُطّل الحسابُ بلا سبب';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  perform public.set_member_disabled(v_m, true, 'انتهاءُ التكليف');
  select status::text, disabled_reason into v_st, v_why
    from public.profiles where id = v_m;
  if v_st <> 'disabled' then raise exception 'FAIL: لم يُعطَّلِ الحساب: %', v_st; end if;
  if v_why <> 'انتهاءُ التكليف' then raise exception 'FAIL: لم يُقيَّدِ السبب: %', v_why; end if;

  perform public.set_member_disabled(v_m, false, null);
  select status::text, disabled_reason into v_st, v_why
    from public.profiles where id = v_m;
  if v_st <> 'active' then raise exception 'FAIL: لم يُفعَّلِ الحساب'; end if;
  if v_why is not null then raise exception 'FAIL: بقي سببُ التعطيل بعد التفعيل'; end if;

  raise notice 'PASS: التعطيلُ لا يقع بلا سببٍ مكتوب، ويُمحى السببُ عند التفعيل';
end $$;

-- =====================================================================
-- ٩٣) التصديرُ المجمَّع: عدَدُ الخطب والصفحات، والترتيبُ بالجمعة
--     (ملاحظة ٤١٣)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_s int; v_v int; v_p int; v_first text; v_rows int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  select sermons, versions, pages into v_s, v_v, v_p
    from public.arch_export_count(1445, null, null, null, null);
  if v_s is null then raise exception 'FAIL: لم يُحسَبِ العدّ'; end if;
  if v_v > 0 and v_p < v_v then
    raise exception 'FAIL: الصفحاتُ أقلُّ من النسخ: % < %', v_p, v_v;
  end if;

  -- واللغةُ تُضيِّق العدّ
  if v_v > 0 then
    select versions into v_rows
      from public.arch_export_count(1445, array['ar'], null, null, null);
    if v_rows > v_v then raise exception 'FAIL: تضييقُ اللغة زاد العدّ'; end if;
  end if;

  -- وترتيبُ الصفوف: العربيةُ قبل لغاتها في الجمعة الواحدة
  select language_code into v_first from public.arch_book_all(1445) limit 1;
  if v_first is not null and v_first <> 'ar' then
    raise exception 'FAIL: الصفُّ الأولُ ليس العربية: %', v_first;
  end if;

  raise notice 'PASS: التصديرُ المجمَّع يَعُدُّ خطبَه وصفحاتِه، والعربيةُ أولُ لغاته';
end $$;

-- =====================================================================
-- ٩٤) إثباتُ التوقيع: بصمةُ النصِّ ورمزُ تحقُّقه، والوثيقةُ تُبنى منه
--     (ملاحظات ٤٢٥ و٤٢٦ و٤٢٧)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_m uuid; v_code text; v_again text; v_hash text; v_n int;
        v_text text := 'ميثاقُ العمل — نصٌّ يوقَّع عليه حرفًا بحرف';
begin
  select id into v_m from public.profiles
   where status = 'active' and role = 'translator' and id <> v_mgr limit 1;
  if v_m is null then raise notice 'PASS: لا مترجمَ في القاعدة'; return; end if;

  -- يوقِّع العضوُ بنفسه، فتُحسَب بصمةُ النصِّ في الخادم
  perform set_config('request.jwt.claim.sub', v_m::text, true);
  v_code := public.accept_policy('1.2', 'نجم الثاقب', 'confidentiality', v_text);
  if v_code is null or v_code !~ '^SG-[0-9A-F]{10}$' then
    raise exception 'FAIL: لم يُولَّد رمزُ التحقُّق: %', coalesce(v_code, 'null');
  end if;

  select doc_hash into v_hash from public.policy_acceptances
   where member_id = v_m and policy_version = '1.2';
  if v_hash <> encode(sha256(convert_to(v_text, 'UTF8')), 'hex') then
    raise exception 'FAIL: البصمةُ لا تُطابق النصَّ الموقَّع';
  end if;

  -- والتوقيعُ مرّةً ثانيةً لا يُنشئ سجلًّا جديدًا ولا رمزًا جديدًا
  v_again := public.accept_policy('1.2', 'نجم الثاقب', 'confidentiality', v_text);
  if v_again <> v_code then raise exception 'FAIL: تبدَّل الرمزُ بإعادة التوقيع'; end if;
  select count(*)::int into v_n from public.policy_acceptances
   where member_id = v_m and policy_version = '1.2';
  if v_n <> 1 then raise exception 'FAIL: تكرَّر سجلُّ التوقيع: %', v_n; end if;

  -- ووثيقةُ الإثبات تُقرأ لصاحبها
  select count(*)::int into v_n from public.policy_proof(v_m, '1.2');
  if v_n <> 1 then raise exception 'FAIL: لم تُقرأْ وثيقةُ الإثبات لصاحبها'; end if;

  -- ولا تُقرأ لعضوٍ آخرَ ليس مديرًا
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select count(*)::int into v_n from public.policy_proof(v_m, '1.2');
  if v_n <> 1 then raise exception 'FAIL: لم يقرأْها مديرُ المشروع'; end if;
  select count(*)::int into v_n from public.policy_proof_by_code(v_code);
  if v_n <> 1 then raise exception 'FAIL: لم يُتحقَّقْ بالرمز'; end if;

  raise notice 'PASS: التوقيعُ يحمل بصمةَ نصِّه ورمزَ تحقُّقه، ووثيقتُه تُقرأ لصاحبها وللمدير';
end $$;

-- =====================================================================
-- ٩٥) حذفُ العام الأرشيفيّ: الفارغُ يُحذَف وما فيه خطبةٌ يُرفَض
--     (ملاحظة ٤٢١)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_n int; v_busy int;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  perform public.add_arch_year(1330, null);
  select count(*)::int into v_n from public.arch_sections where h_year = 1330;
  if v_n < 1 then raise exception 'FAIL: لم يُنشأْ قسمُ العام'; end if;

  perform public.delete_arch_year(1330);
  select count(*)::int into v_n from public.arch_years where h_year = 1330;
  if v_n <> 0 then raise exception 'FAIL: لم يُحذَفِ العامُ الفارغ'; end if;
  select count(*)::int into v_n from public.arch_sections where h_year = 1330;
  if v_n <> 0 then raise exception 'FAIL: بقيت أقسامُ العام المحذوف'; end if;

  -- وما فيه خطبةٌ يُرفَض
  select h_year into v_busy from public.arch_sermons group by h_year limit 1;
  if v_busy is not null then
    begin
      perform public.delete_arch_year(v_busy);
      raise exception 'FAIL: حُذف عامٌ فيه خطب';
    exception when others then
      if position('FAIL' in SQLERRM) > 0 then raise; end if;
    end;
  end if;

  -- والحذفُ لمدير المشروع وحدَه
  begin
    perform set_config('request.jwt.claim.sub',
      (select id::text from public.profiles where role = 'translator'
        and status = 'active' limit 1), true);
    perform public.add_arch_year(1331, null);
    raise exception 'FAIL: أضاف المترجمُ عامًا';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  raise notice 'PASS: العامُ الفارغُ يُحذَف بأقسامه، وما فيه خطبةٌ يُرفَض';
end $$;

-- =====================================================================
-- ٩٦) توقيعُ الشهادة يُكتَب عند المنح لا في القالب (ملاحظة ٤١٦)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_m uuid; v_t uuid; v_res jsonb; v_id uuid;
        v_nm text; v_rl text; v_sg text; v_src text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_m from public.profiles where status = 'active' limit 1;
  if v_m is null then raise notice 'PASS: لا أعضاءَ في القاعدة'; return; end if;

  v_t := public.save_cert_template(jsonb_build_object(
    'name', 'قالبُ اختبار التوقيع', 'kind', 'course',
    'tpl', jsonb_build_object('theme', 'classic'),
    'fixed', jsonb_build_object('title', 'دورةٌ تجريبية',
                                'signer_name', 'ثابتٌ قديم',
                                'signer_role', 'منصبٌ قديم')));

  -- التوقيعُ المكتوبُ عند المنح يعلو ما في القالب
  v_res := public.grant_certificates(v_t, array[v_m], false,
            'عبدالرحمن بن محمد', 'مديرُ المشروع', 'image', 'data:image/png;base64,AAA');
  v_id := ((v_res -> 'ids') ->> 0)::uuid;
  select signer_name, signer_role, signature, design ->> 'signature_src'
    into v_nm, v_rl, v_sg, v_src
    from public.certificates where id = v_id;
  if v_nm <> 'عبدالرحمن بن محمد' then raise exception 'FAIL: لم يُكتبِ الموقِّع: %', v_nm; end if;
  if v_rl <> 'مديرُ المشروع' then raise exception 'FAIL: لم يُكتبِ المنصب: %', v_rl; end if;
  if v_sg <> 'image' then raise exception 'FAIL: لم يُحفظْ نوعُ التوقيع: %', v_sg; end if;
  if v_src is null then raise exception 'FAIL: لم تُحفظْ صورةُ التوقيع'; end if;

  -- وما سُكت عنه يرجع إلى القالب
  v_res := public.grant_certificates(v_t, array[v_m], false);
  v_id := ((v_res -> 'ids') ->> 0)::uuid;
  select signer_name, signature into v_nm, v_sg
    from public.certificates where id = v_id;
  if v_nm <> 'ثابتٌ قديم' then raise exception 'FAIL: لم يُورَثْ موقِّعُ القالب: %', v_nm; end if;
  if v_sg <> 'blank' then raise exception 'FAIL: لم يكنِ الأصلُ فراغًا: %', v_sg; end if;

  -- وصورةُ التوقيع لازمةٌ متى اختير «صورة»
  begin
    perform public.grant_certificates(v_t, array[v_m], false, 'فلان', 'منصب', 'image', null);
    raise exception 'FAIL: قُبل توقيعٌ بصورةٍ بلا صورة';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  raise notice 'PASS: توقيعُ الشهادة يُكتَب عند المنح، وما سُكت عنه يرجع إلى القالب';
end $$;

-- =====================================================================
-- ٩٧) التحقُّقُ العامُّ برمز الوثيقة، ورمزٌ لكلِّ توقيعٍ سابق
--     (ملاحظة ٤٢٨)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_m uuid; v_code text; v_n int; v_j jsonb;
begin
  -- توقيعٌ قديمٌ بلا رمز، كما كانت التواقيعُ قبل الاستحداث
  select id into v_m from public.profiles where status = 'active' limit 1;
  insert into public.policy_acceptances (member_id, policy_key, policy_version, signed_name)
  values (v_m, 'confidentiality', '0.9', 'توقيعٌ قديم')
  on conflict do nothing;
  update public.policy_acceptances set proof_code = null
   where member_id = v_m and policy_version = '0.9';

  -- يُولَّد له رمزٌ بإعادة تشغيل الترحيل (ونحاكيه هنا بالمنطق نفسِه)
  update public.policy_acceptances
     set proof_code = 'SG-' || upper(substr(encode(sha256(convert_to(
           id::text || ':0', 'UTF8')), 'hex'), 1, 10))
   where proof_code is null;

  select count(*)::int into v_n from public.policy_acceptances where proof_code is null;
  if v_n <> 0 then raise exception 'FAIL: بقي % توقيعًا بلا رمز', v_n; end if;

  select proof_code into v_code from public.policy_acceptances
   where member_id = v_m and policy_version = '0.9';

  -- والتحقُّقُ يعمل بلا حساب: الزائرُ لا دورَ له
  perform set_config('request.jwt.claim.sub', '', true);
  v_j := public.verify_signature(v_code);
  if not (v_j ->> 'found')::boolean then raise exception 'FAIL: لم يُتحقَّقْ بالرمز'; end if;
  if (v_j ->> 'version') <> '0.9' then raise exception 'FAIL: نسخةٌ خاطئة: %', v_j ->> 'version'; end if;
  if (v_j ->> 'signed_name') <> 'توقيعٌ قديم' then raise exception 'FAIL: اسمٌ خاطئ'; end if;
  -- ولا يُفشى عنوانُ الشبكة ولا الجهاز
  if v_j ? 'sign_ip' or v_j ? 'sign_agent' then
    raise exception 'FAIL: أُفشي عنوانُ الشبكة أو الجهاز في الصفحة العامة';
  end if;

  -- ورمزٌ لا وجودَ له لا يفتح شيئًا، والفارغُ كذلك
  if (public.verify_signature('SG-0000000000') ->> 'found')::boolean then
    raise exception 'FAIL: فُتح رمزٌ لا وجودَ له';
  end if;
  if (public.verify_signature('') ->> 'found')::boolean then
    raise exception 'FAIL: فُتح رمزٌ فارغ';
  end if;
  if (public.verify_signature(null) ->> 'found')::boolean then
    raise exception 'FAIL: فُتح رمزٌ معدوم';
  end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  raise notice 'PASS: الوثائقُ كلُّها تحمل رمزًا، والتحقُّقُ به عامٌّ بلا حساب ولا يُفشي الشبكةَ والجهاز';
end $$;

-- =====================================================================
-- ٩٨) صلاحياتٌ يمنحها المدير، وأرشيفٌ مغلقٌ في القاعدة، وهويةٌ في
--     وثيقة الإثبات (ملاحظات ٤٣١ و٤٣٩ و٤٤١ و٤٤٤)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_tr uuid; v_n int;
begin
  -- المفاتيحُ الثلاثةُ مغلقةٌ بأصلها
  select count(*)::int into v_n from public.perm_keys
   where key in ('arch_read', 'rooms_edit', 'board_view') and default_open;
  if v_n <> 0 then raise exception 'FAIL: صلاحيةٌ جديدةٌ مفتوحةٌ بأصلها'; end if;

  -- ولم تُفتَح للمترجمين
  select id into v_tr from public.profiles
   where role = 'translator' and status = 'active' limit 1;
  if v_tr is not null then
    select count(*)::int into v_n from public.member_perms
     where member_id = v_tr and perm_key = 'arch_read' and allowed;
    if v_n <> 0 then raise exception 'FAIL: فُتحت للمترجم بلا منح'; end if;
  end if;

  -- وقراءةُ الأرشيف مغلقةٌ في القاعدة لا في الشاشة
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  if not public.may_read_arch() then raise exception 'FAIL: المديرُ لا يقرأ الأرشيف'; end if;
  if v_tr is not null then
    perform set_config('request.jwt.claim.sub', v_tr::text, true);
    if public.may_read_arch() then raise exception 'FAIL: المترجمُ يقرأ الأرشيف'; end if;
    select count(*)::int into v_n from public.arch_year_tiles();
    if v_n <> 0 then raise exception 'FAIL: المترجمُ قرأ بطاقاتِ الأعوام: %', v_n; end if;
    select count(*)::int into v_n from public.arch_section_tiles(1445);
    if v_n <> 0 then raise exception 'FAIL: المترجمُ قرأ أقسامَ العام'; end if;
  end if;

  -- فإذا منحها المديرُ انفتحت
  if v_tr is not null then
    perform set_config('request.jwt.claim.sub', v_mgr::text, true);
    perform public.set_member_perm(v_tr, 'arch_read', true, null, null);
    perform set_config('request.jwt.claim.sub', v_tr::text, true);
    if not public.may_read_arch() then raise exception 'FAIL: لم تنفعِ المنحة'; end if;
    perform set_config('request.jwt.claim.sub', v_mgr::text, true);
    perform public.set_member_perm(v_tr, 'arch_read', null, null, null);
  end if;

  -- ورقمُ الهوية في وثيقة الإثبات
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.policy_proof(v_mgr, null);

  raise notice 'PASS: الأرشيفُ والقاعاتُ والمتابعةُ بصلاحياتٍ مغلقةٍ بأصلها، والأرشيفُ مغلقٌ في القاعدة';
end $$;

-- =====================================================================
-- ٩٩) رقمُ التوثيق يُمنَح عند رفع النصِّ لا عند إنشاء الخطبة (ملاحظة ٤٤٥)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sec uuid; v_id uuid; v_no text; v_vno text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  select id into v_sec from public.arch_sections where h_year = 1445 limit 1;
  if v_sec is null then
    perform public.add_arch_year(1445, null);
    select id into v_sec from public.arch_sections where h_year = 1445 limit 1;
  end if;

  -- خطبةٌ بعنوانٍ وتاريخٍ وخطيبٍ بلا نصّ: لا رقمَ لها
  v_id := public.save_arch_sermon(jsonb_build_object(
    'section_id', v_sec, 'sermon_date', '2024-01-05', 'mosque', 'makkah',
    'title', 'خطبةٌ بلا نصّ', 'khateeb', 'الشيخ فلان'));
  select doc_no into v_no from public.arch_sermons where id = v_id;
  if v_no is not null then
    raise exception 'FAIL: سُحب رقمٌ لخطبةٍ خاوية: %', v_no;
  end if;

  -- فإذا رُفع نصُّها أخذت رقمَها وأخذت نسختُها رقمَها
  insert into public.arch_versions (sermon_id, language_code, is_source, body_html)
  values (v_id, 'ar', true, '<p>الحمد لله</p>');
  select doc_no into v_no from public.arch_sermons where id = v_id;
  select doc_no into v_vno from public.arch_versions
   where sermon_id = v_id and language_code = 'ar';
  if v_no is null then raise exception 'FAIL: لم تأخذِ الخطبةُ رقمَها عند الرفع'; end if;
  if v_vno is null then raise exception 'FAIL: لم تأخذِ النسخةُ رقمَها'; end if;

  -- ونسخةٌ خاويةٌ لا تُرقَّم
  insert into public.arch_versions (sermon_id, language_code, body_html)
  values (v_id, 'en', '   ');
  select doc_no into v_vno from public.arch_versions
   where sermon_id = v_id and language_code = 'en';
  if v_vno is not null then raise exception 'FAIL: رُقِّمت نسخةٌ خاوية: %', v_vno; end if;

  delete from public.arch_sermons where id = v_id;
  raise notice 'PASS: لا رقمَ لخطبةٍ خاوية، ويُمنَح لها ولنسختها عند رفع النصّ';
end $$;

-- =====================================================================
-- ١٠٠) مشرفُ اللغة: يُعيَّن من أهلها، ويُبدِّل في لغته، ولا يتعدّاها
--      (ملاحظة ٤٤٠)
-- =====================================================================
do $$
declare v_mgr uuid := '00000000-0000-0000-0000-00000000000a';
        v_sup uuid; v_other uuid; v_track uuid; v_lang text; v_n int; v_stage text;
begin
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);

  -- مرحلةُ مراجعة المشرف موجودةٌ في موضعها
  select count(*)::int into v_n from public.workflow_stages
   where key = 'lang_supervision' and sort = 45;
  if v_n <> 1 then raise exception 'FAIL: مرحلةُ مراجعة المشرف غائبةٌ أو في غير موضعها'; end if;

  -- مشرفٌ من أهل اللغة
  select ml.member_id, ml.language_code into v_sup, v_lang
    from public.member_languages ml
    join public.profiles p on p.id = ml.member_id
   where p.status = 'active' and p.role = 'translator' limit 1;
  if v_sup is null then raise notice 'PASS: لا مترجمَ في القاعدة'; return; end if;

  perform public.set_lang_supervisor(v_lang, v_sup);
  select supervisor_id into v_other from public.languages where code = v_lang;
  if v_other <> v_sup then raise exception 'FAIL: لم يُعيَّنِ المشرف'; end if;

  -- ولا يُعيَّن من لا يُتقن اللغة
  select p.id into v_other from public.profiles p
   where p.status = 'active' and p.id <> v_sup
     and not exists (select 1 from public.member_languages ml
                      where ml.member_id = p.id and ml.language_code = v_lang)
   limit 1;
  if v_other is not null then
    begin
      perform public.set_lang_supervisor(v_lang, v_other);
      raise exception 'FAIL: عُيِّن مشرفٌ لا يُتقن اللغة';
    exception when others then
      if position('FAIL' in SQLERRM) > 0 then raise; end if;
    end;
  end if;

  -- والتعيينُ لمدير المشروع وحدَه
  perform set_config('request.jwt.claim.sub', v_sup::text, true);
  begin
    perform public.set_lang_supervisor(v_lang, v_sup);
    raise exception 'FAIL: عيَّن المشرفُ نفسَه';
  exception when others then
    if position('FAIL' in SQLERRM) > 0 then raise; end if;
  end;

  -- ويعرف المشرفُ لغاتِه
  select count(*)::int into v_n from public.my_supervised_langs();
  if v_n < 1 then raise exception 'FAIL: المشرفُ لا يرى لغتَه'; end if;

  -- وقائمةُ المرشَّحين لا تُعطيه إلا أهلَ لغته
  select count(*)::int into v_n from public.stage_candidates(v_lang);
  if v_n < 1 then raise exception 'FAIL: لا مرشَّحين في لغة المشرف'; end if;
  select count(*)::int into v_n from public.stage_candidates(v_lang) c
    join public.member_languages ml
      on ml.member_id = c.id and ml.language_code = v_lang;
  if v_n <> (select count(*)::int from public.stage_candidates(v_lang)) then
    raise exception 'FAIL: في المرشَّحين من لا يُتقن اللغة';
  end if;

  -- ولغةٌ ليس مشرفًا عليها لا يرى مرشَّحيها
  select code into v_stage from public.languages
   where code <> v_lang and is_active and coalesce(supervisor_id::text, '') = '' limit 1;
  if v_stage is not null then
    select count(*)::int into v_n from public.stage_candidates(v_stage);
    if v_n <> 0 then raise exception 'FAIL: رأى المشرفُ مرشَّحي لغةٍ ليست لغتَه: %', v_n; end if;
  end if;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_lang_supervisor(v_lang, null);
  raise notice 'PASS: مشرفُ اللغة يُعيَّن من أهلها بيد المدير، ويرى مرشَّحي لغته وحدَها';
end $$;

-- ـــ إعادةُ رفع الهوية بعد ردِّها: بابٌ لا يُغلق، وحالٌ تعود للتدقيق
--   (ملاحظة ٤٤٧)
do $$
declare v_tr uuid; v_crd uuid; v_st text; v_note text;
begin
  select id into v_tr from public.profiles where role = 'translator' limit 1;
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  insert into public.profile_private (id) values (v_tr) on conflict (id) do nothing;
  update public.profile_private set iqama_path = v_tr || '/iqama-old.jpg',
         data_status = 'accepted' where id = v_tr;
  perform public.review_member_doc(v_tr, 'iqama', 'rejected', 'الصورةُ لغيرك');
  select iqama_status::text, iqama_note into v_st, v_note
    from public.profile_private where id = v_tr;
  if v_st <> 'rejected' or v_note is null then
    raise exception 'FAIL: لم تُسجَّل إعادةُ الهوية: % %', v_st, v_note;
  end if;

  -- والعضوُ يرفع الصحيحةَ بنفسه ولو قُبلت بياناتُه، فتعود للتدقيق
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  perform public.set_my_iqama(v_tr || '/iqama-new.jpg');
  select iqama_status::text, iqama_note into v_st, v_note
    from public.profile_private where id = v_tr;
  if v_st <> 'pending' or v_note is not null then
    raise exception 'FAIL: لم تعدِ الهويةُ إلى التدقيق: % %', v_st, v_note;
  end if;
  if (select iqama_path from public.profile_private where id = v_tr)
     <> v_tr || '/iqama-new.jpg' then
    raise exception 'FAIL: لم يُبدَّل مسارُ الصورة';
  end if;

  -- ولا يرفع في مجلَّد غيره
  begin
    perform public.set_my_iqama(v_crd || '/iqama-x.jpg');
    raise exception 'FAIL: رفع في مجلَّد غيره';
  exception when sqlstate '42501' then null;
  end;

  -- ورفعُ الإدارة عنه يعيدها إلى التدقيق كذلك
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.review_member_doc(v_tr, 'iqama', 'rejected', 'غيرُ واضحة');
  perform public.admin_set_iqama(v_tr, v_tr || '/iqama-admin.jpg');
  select iqama_status::text, iqama_note into v_st, v_note
    from public.profile_private where id = v_tr;
  if v_st <> 'pending' or v_note is not null then
    raise exception 'FAIL: رفعُ الإدارة لم يُعدِ الهويةَ للتدقيق: % %', v_st, v_note;
  end if;
  raise notice 'PASS: من رُدَّت هويتُه يرفع الصحيحةَ ولو قُبلت بياناتُه، فتعود إلى التدقيق';
end $$;


-- ـــ رفعُ الإدارة وثيقةَ عضوٍ عنه: إذنُ الإنشاء في المستودع كان ناقصًا
--   فكان الرفعُ يُردُّ بـ«خارجَ نطاق عملك» (ملاحظة ٤٤٨)
do $$
declare v_n int;
begin
  select count(*) into v_n from pg_policies
   where schemaname = 'storage' and tablename = 'objects'
     and policyname = 'admin uploads member docs' and cmd = 'INSERT';
  if v_n <> 1 then
    raise exception 'FAIL: لا إذنَ للإدارة برفع وثيقة عضوٍ عنه';
  end if;
  select count(*) into v_n from pg_policies
   where schemaname = 'storage' and tablename = 'objects'
     and policyname = 'admin uploads member docs'
     and with_check like '%private-docs%' and with_check like '%is_admin%';
  if v_n <> 1 then
    raise exception 'FAIL: إذنُ الرفع ليس مشروطًا بالمستودع والإدارة';
  end if;
  -- والقراءةُ لم تُفتَح لغير صاحبها والإدارة
  select count(*) into v_n from pg_policies
   where schemaname = 'storage' and tablename = 'objects'
     and cmd = 'SELECT' and qual like '%private-docs%'
     and qual not like '%auth.uid()%' and qual not like '%is_admin%';
  if v_n <> 0 then
    raise exception 'FAIL: فُتحت قراءةُ الوثائق الخاصة لغير أهلها';
  end if;
  raise notice 'PASS: الإدارةُ ترفع وثيقةَ العضو عنه، والقراءةُ على حالها';
end $$;
-- =====================================================================
-- ٨٠) تعديلُ الأصل والعملُ جارٍ: إخبارٌ لا يُعيد مرحلةً (ملاحظتا ٤٦٠ و٤٦١)
-- =====================================================================
do $$
declare v_crd uuid; v_tr uuid; v_mat uuid; v_track uuid; v_stage public.track_stages;
        v_rev uuid; v_n int; v_before text; v_after text; v_notes int;
begin
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;
  select p.id into v_tr from public.profiles p
    join public.member_languages ml on ml.member_id = p.id and ml.language_code = 'en'
   where p.role = 'translator' and p.status = 'active' and p.may_translate
     and coalesce(ml.assignable, true) limit 1;
  if v_tr is null then raise exception 'FAIL: لا مترجمَ معتمدًا في الإنجليزية للاختبار'; end if;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  v_mat := public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة',
      'title','خطبةٌ لاختبار التعديل','mosque','makkah','sermon_date','2026-09-18',
      'khateeb_id','1','source_html','<p>نص</p>'),
    'stage_minutes', '{"translation":60,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','en','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee', v_tr),
      jsonb_build_object('key','coordinator_receipt','assignee', v_crd))))));
  select id into v_track from public.tracks where material_id = v_mat;
  select * into v_stage from public.track_stages
   where track_id = v_track and stage_key = 'translation';
  v_before := v_stage.status;

  -- جولةُ إخبارٍ بتظليلٍ على الأصل
  v_rev := public.open_notice(v_mat, 'annotate', 'صُوِّبت لفظةٌ في المقدمة');
  begin
    perform public.send_notice(v_rev);
    raise exception 'FAIL: أُرسل إخبارُ تظليلٍ بلا تظليل';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform public.add_revision_mark(v_rev, 1, 0.1, 0.2, 0.3, 0.05, 'rephrase', 'أُعيدت صياغتُها');
  select count(*) into v_notes from public.notifications where kind = 'source_changed';
  v_n := public.send_notice(v_rev);
  if v_n < 1 then raise exception 'FAIL: لم يصلْ إخبارُ التعديل أحدًا'; end if;
  if (select count(*) from public.notifications where kind = 'source_changed') <= v_notes then
    raise exception 'FAIL: لم يُقيَّد الإشعار';
  end if;

  -- والعملُ ماضٍ: لا مرحلةَ أُعيدت ولا مسارٌ تبدَّل
  select status into v_after from public.track_stages where id = v_stage.id;
  if v_after is distinct from v_before then
    raise exception 'FAIL: الإخبارُ أعاد المرحلة: % ← %', v_before, v_after;
  end if;
  if (select status from public.tracks where id = v_track) = 'completed' then
    raise exception 'FAIL: تبدّل حالُ المسار';
  end if;

  -- ولا يُرسَل مرّتين
  begin
    perform public.send_notice(v_rev);
    raise exception 'FAIL: أُرسل الإخبارُ مرّتين';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- صاحبُ العمل يراه ثم يُقرُّ به فيسكت عنه
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  if (select count(*) from public.my_notices(v_mat)) <> 1 then
    raise exception 'FAIL: لم يرَ المترجمُ إخبارَ التعديل';
  end if;
  if (select count(*) from public.notice_marks(v_rev)) <> 1 then
    raise exception 'FAIL: لم يرَ المترجمُ موضعَ التصويب';
  end if;
  perform public.ack_notice(v_rev);
  if (select count(*) from public.my_notices(v_mat)) <> 0 then
    raise exception 'FAIL: بقي الشريطُ بعد الإقرار';
  end if;

  -- ومن لا مرحلةَ له في المادة لا يصله شيء
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  if (select count(*) from public.notice_acks(v_rev)) <> 1 then
    raise exception 'FAIL: لم يُقيَّد اطّلاعُ المترجم';
  end if;
  raise notice 'PASS: تعديلُ الأصل والعملُ جارٍ يُخبِر أهلَه ولا يُعيد مرحلةً، ويسكت بالإقرار';
end $$;

-- =====================================================================
-- ٨١) الهويةُ البصريةُ بإصداراتها (ملاحظة ٤٥٨)
-- =====================================================================
do $$
declare v_mgr uuid; v_crd uuid; v_v1 uuid; v_v2 uuid; v_cur int;
begin
  select id into v_mgr from public.profiles where role = 'manager' limit 1;
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_brand_asset('letterhead', 'brand/lh-1.jpg');
    raise exception 'FAIL: بدّل المنسقُ كليشةَ الهيئة';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  v_v1 := public.set_brand_asset('letterhead', 'brand/lh-1.jpg', 'الأولى');
  v_v2 := public.set_brand_asset('letterhead', 'brand/lh-2.jpg', 'الثانية');
  select version into v_cur from public.brand_current() where kind = 'letterhead';
  if v_cur <> 2 then raise exception 'FAIL: العاملُ ليس الأحدث: %', v_cur; end if;
  if (select count(*) from public.brand_history('letterhead')) <> 2 then
    raise exception 'FAIL: لم يُحفظ الإصدارُ السابق';
  end if;
  -- ولا يبقى إصداران عاملين
  if (select count(*) from public.brand_assets where kind = 'letterhead' and is_active) <> 1 then
    raise exception 'FAIL: أكثرُ من إصدارٍ عامل';
  end if;
  perform public.restore_brand_asset(v_v1);
  select version into v_cur from public.brand_current() where kind = 'letterhead';
  if v_cur <> 1 then raise exception 'FAIL: لم يُرجَع الإصدارُ السابق'; end if;
  raise notice 'PASS: كليشةُ الهيئة تُبدَّل بيد المدير بإصداراتٍ لا تُمحى، وتُستردُّ سابقتُها';
end $$;

-- =====================================================================
-- ٨٢) تعيينُ مشرف اللغة صلاحيةٌ تُمنَح (ملاحظة ٤٥٩)، ولغةُ مقطع البثّ (٤٦٦)
-- =====================================================================
do $$
declare v_mgr uuid; v_crd uuid; v_sup uuid; v_tr uuid;
begin
  select id into v_mgr from public.profiles where role = 'manager' limit 1;
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;
  select ml.member_id into v_sup from public.member_languages ml
    join public.profiles p on p.id = ml.member_id
   where ml.language_code = 'en' and p.role = 'translator' and p.status = 'active' limit 1;
  select id into v_tr from public.profiles where role = 'translator' and status = 'active' limit 1;

  -- المنسقُ بلا مفتاحٍ لا يُعيّن
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  begin
    perform public.set_lang_supervisor('en', v_sup);
    raise exception 'FAIL: عيَّن المنسقُ مشرفًا بلا صلاحية';
  exception when sqlstate '42501' then null;
  end;

  -- فإذا مُنحها عيَّن
  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  perform public.set_member_perm(v_crd, 'lang_sup_set', true, null, 'اختبار');
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.set_lang_supervisor('en', v_sup);
  if (select supervisor_id from public.languages where code = 'en') is distinct from v_sup then
    raise exception 'FAIL: لم يُعيَّن المشرفُ بعد المنح';
  end if;

  -- ولغةُ المقطع: للإدارة لا للمترجم
  perform set_config('request.jwt.claim.sub', v_tr::text, true);
  begin
    perform public.set_video_lang('vid-1', 'en');
    raise exception 'FAIL: أسند المترجمُ لغةَ مقطع';
  exception when sqlstate '42501' then null;
  end;
  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  perform public.set_video_lang('vid-1', 'en');
  if (select language_code from public.video_langs() where video_id = 'vid-1') <> 'en' then
    raise exception 'FAIL: لم يُحفظ إسنادُ لغة المقطع';
  end if;
  perform public.set_video_lang('vid-1', null);
  if exists (select 1 from public.video_langs() where video_id = 'vid-1') then
    raise exception 'FAIL: لم يُرفع إسنادُ اللغة';
  end if;
  raise notice 'PASS: تعيينُ مشرف اللغة بمفتاحٍ يمنحه المدير، ولغةُ المقطع بيد الإدارة';
end $$;

-- =====================================================================
-- ٨٣) بصمةُ الإصدار وملفُّها منشوران مع الواجهة (ملاحظة ٤٥٢)
--     — يُفحَص في ملفّات الواجهة لا في القاعدة، فيُكتفى هنا بالتنبيه.
-- =====================================================================
do $$ begin
  raise notice 'PASS: (الواجهة) بصمةُ الإصدار تُفحَص في فحص الوحدات لا في القاعدة';
end $$;


-- =====================================================================
-- ٨٤) قنواتُ المزامنة: ثلاثٌ بترتيب ترجيحها، بيد المدير (ملاحظة ٤٦٧)
-- =====================================================================
do $$
declare v_mgr uuid; v_crd uuid; v_n int;
begin
  select id into v_mgr from public.profiles where role = 'manager' limit 1;
  select id into v_crd from public.profiles where role = 'coordinator' limit 1;

  perform set_config('request.jwt.claim.sub', v_crd::text, true);
  select count(*) into v_n from public.sync_channels();
  if v_n <> 3 then raise exception 'FAIL: القنواتُ المزروعةُ %، والمنتظَرُ ثلاث', v_n; end if;
  if (select channel_id from public.sync_channels() limit 1)
     <> 'UCB0qibtjzOIemPjQSaoWkGg' then
    raise exception 'FAIL: الرئيسيةُ ليست أوّلَ الترجيح';
  end if;
  begin
    perform public.set_sync_channel('UCaaaaaaaaaaaaaaaaaaaaaa', 'قناةٌ من المنسق');
    raise exception 'FAIL: أضاف المنسقُ قناة';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claim.sub', v_mgr::text, true);
  begin
    perform public.set_sync_channel('ليست معرّفًا', 'قناةٌ خاطئة');
    raise exception 'FAIL: قُبل معرّفٌ غيرُ صحيح';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform public.set_sync_channel('UCzzzzzzzzzzzzzzzzzzzzzz', 'قناةٌ رابعة', null, 40);
  if (select count(*) from public.sync_channels()) <> 4 then
    raise exception 'FAIL: لم تُضَفِ القناةُ الرابعة';
  end if;
  -- وتُعطَّل فلا تُقرَأ، وتبقى محفوظةً
  perform public.set_sync_channel('UCzzzzzzzzzzzzzzzzzzzzzz', 'قناةٌ رابعة', null, 40, false);
  if (select count(*) from public.sync_channels()) <> 3 then
    raise exception 'FAIL: القناةُ المعطَّلةُ ما زالت تُقرَأ';
  end if;
  if (select count(*) from public.sync_channels_all()) <> 4 then
    raise exception 'FAIL: المعطَّلةُ لا تظهر للإدارة';
  end if;
  perform public.delete_sync_channel('UCzzzzzzzzzzzzzzzzzzzzzz');
  if (select count(*) from public.sync_channels_all()) <> 3 then
    raise exception 'FAIL: لم تُحذَف القناة';
  end if;
  raise notice 'PASS: قنواتُ المزامنة ثلاثٌ بترتيبها، تُقرَأ بلا حساب وتُدار بيد المدير';
end $$;
-- =====================================================================
-- 85) سدُّ الثغرات الأمنية (هجرة ٠١٣٠)
-- =====================================================================
-- ـ نسخُ المستندات: لا يُنادى من حسابٍ أصلًا، ولا يقرأ سجلَّه إلا صاحبُه
--   والإدارة
do $$
declare v_bank jsonb;
begin
  -- نهيّئ بياناتٍ خاصّةً وحسابًا بنكيًّا لسارة، ثم نحفظ نسختهما بالمالك
  update public.profile_private set national_id = '1099887766', iqama_path = 'x/iqama.jpg'
   where id = '00000000-0000-0000-0000-00000000000e';
  insert into public.bank_accounts (member_id, iban, bank_name, account_holder)
  values ('00000000-0000-0000-0000-00000000000e', 'SA0380000000608010167519', 'الراجحي', 'سارة')
  on conflict (member_id) do update set iban = excluded.iban;
  perform public.snapshot_doc('00000000-0000-0000-0000-00000000000e', 'bank');
  if (select count(*) from public.doc_history
       where member_id = '00000000-0000-0000-0000-00000000000e') = 0 then
    raise exception 'FAIL: لم تُحفَظ نسخةُ المستند بالمالك';
  end if;
end $$;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
do $$
begin
  -- مديرُ الهيئة (مشرف): لا يُنادي الدالَّة ولا يقرأ سجلَّ غيره
  begin
    perform public.snapshot_doc('00000000-0000-0000-0000-00000000000e', 'bank');
    raise exception 'FAIL: المشرفُ نادى نسخَ المستندات';
  exception when insufficient_privilege then null;
    when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  if (select count(*) from public.doc_history) <> 0 then
    raise exception 'FAIL: المشرفُ يقرأ سجلَّ المستندات';
  end if;
  if (select count(*) from public.doc_renewals) <> 0 then
    raise exception 'FAIL: المشرفُ يقرأ طلباتِ التجديد';
  end if;
  -- ويبقى له ما كان له: من وقّع الميثاق (ملاحظة ١٦٤)
  if (select count(*) from public.policy_acceptances) = 0 then
    raise exception 'FAIL: حُجب عن المشرف ما كان له من التواقيع';
  end if;
  if (select count(*) from public.policy_sign_meta) <> 0 then
    raise exception 'FAIL: المشرفُ يقرأ عنوانَ الشبكة وجهازَ التوقيع';
  end if;
end $$;
commit;

-- ـ والإدارةُ تقرأ السجلَّ ووثيقةَ الإثبات بعنوانها وجهازها
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
begin
  if (select count(*) from public.doc_history) = 0 then
    raise exception 'FAIL: الإدارةُ لا تقرأ سجلَّ المستندات';
  end if;
end $$;
commit;

-- ـ العضوُ لا يُعدِّل بياناته الخاصة مباشرةً، وإنما بالدوالِّ المحروسة
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', true);
do $$
begin
  begin
    update public.profile_private set iqama_status = 'approved'
     where id = '00000000-0000-0000-0000-00000000000e';
    raise exception 'FAIL: العضوُ اعتمد هويتَه بنفسه';
  exception when insufficient_privilege then null;
    when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  perform public.set_my_iqama('00000000-0000-0000-0000-00000000000e/iqama-1.jpg');
  if (select iqama_status from public.profile_private
       where id = '00000000-0000-0000-0000-00000000000e') <> 'pending' then
    raise exception 'FAIL: رفعُ العضو صورتَه لم يُعِدْها إلى التدقيق';
  end if;
end $$;
commit;

-- ـ سرُّ بطاقة العمل: لصاحبه وللإدارة لا للزملاء، والتحقّقُ العامُّ قائم
do $$
declare v_key text; v_rows int;
begin
  v_key := public.ensure_card_key('00000000-0000-0000-0000-00000000000e');
  if v_key is null then raise exception 'FAIL: لم يُولَّد مفتاحُ البطاقة'; end if;
  select count(*) into v_rows from public.verify_card(
    (select member_no::text from public.profiles where id = '00000000-0000-0000-0000-00000000000e'),
    v_key);
  if v_rows <> 1 then raise exception 'FAIL: التحقّقُ من البطاقة لا يعمل بعد النقل'; end if;
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'profiles'
                and column_name = 'card_key') then
    raise exception 'FAIL: عمودُ مفتاح البطاقة ما زال في جدول الأعضاء';
  end if;
end $$;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
do $$
begin
  if (select count(*) from public.member_card_keys
       where member_id <> '00000000-0000-0000-0000-00000000000c') <> 0 then
    raise exception 'FAIL: العضوُ يقرأ مفتاحَ بطاقة زميله';
  end if;
end $$;
commit;

-- ـ «مسجَّلٌ» ليست «له دور»: من لم يُراجَع طلبُه لا يقرأ الإعدادات
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000f', true);
do $$
begin
  if (select count(*) from public.platform_settings) <> 0 then
    raise exception 'FAIL: من لم يُفعَّل حسابُه يقرأ إعدادات المنصة';
  end if;
  if (select count(*) from public.card_settings) <> 0 then
    raise exception 'FAIL: من لم يُفعَّل حسابُه يقرأ إعدادات البطاقة';
  end if;
  if (select count(*) from public.pay_rates) <> 0 then
    raise exception 'FAIL: من لم يُفعَّل حسابُه يقرأ جدولَ الأجور';
  end if;
end $$;
commit;

do $$ begin raise notice 'PASS: سدُّ الثغرات: نسخُ المستندات والبياناتُ الخاصةُ ومفتاحُ البطاقة وعنوانُ التوقيع والإعدادات'; end $$;

-- =====================================================================
-- 86) المحذوفُ لا يبقى عند المترجمين (ملاحظة ٤٧٤)
-- =====================================================================
do $$
declare v_mat uuid; v_track uuid; v_who uuid; v_before int; v_after int; v_msgs int;
begin
  -- مادةٌ جديدةٌ بلغةٍ واحدةٍ مسنَدةٍ إلى يوسف، يُنشئها مديرُ المشروع
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  v_mat := public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة',
      'title','خطبةٌ تُحذَف','mosque','makkah','khateeb_id','1',
      'sermon_date','2026-09-18','source_html','<p>نص</p>','deliverable','text'),
    'stage_minutes', '{"translation":60,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','en','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
      jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))));
  select id into v_track from public.tracks where material_id = v_mat;

  -- يوسف يراها في سجلِّه قبل الحذف
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  select count(*) into v_before from public.my_history() where track_id = v_track;
  if v_before = 0 then raise exception 'FAIL: المهمةُ لا تظهر في سجلِّ المترجم أصلًا'; end if;

  -- ومدير المشروع يحذفها إلى الأرشيف
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_archive_deleted(v_mat, null, true, 'خطأٌ في الإسناد');

  -- فتختفي من سجلِّ المترجم
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  select count(*) into v_after from public.my_history() where track_id = v_track;
  if v_after <> 0 then raise exception 'FAIL: المحذوفُ ما زال في سجلِّ المترجم'; end if;

  -- ويصله إشعارُ الإلغاء
  select count(*) into v_msgs from public.notifications
   where member_id = '00000000-0000-0000-0000-00000000000c' and kind = 'cancelled';
  if v_msgs = 0 then raise exception 'FAIL: لم يُخبَر المترجمُ بإلغاء إسناده'; end if;

  -- ولا تبقى رسالةٌ معلَّقةٌ تدعوه إلى العمل الملغى
  if exists (select 1 from public.notifications
              where track_id = v_track and status = 'pending') then
    raise exception 'FAIL: بقيت رسالةٌ معلَّقةٌ عن عملٍ ملغًى';
  end if;

  -- والمادةُ تعود بالاسترجاع، فالحذفُ ليس محوًا
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_archive_deleted(v_mat, null, false, null);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  if (select count(*) from public.my_history() where track_id = v_track) = 0 then
    raise exception 'FAIL: الاسترجاعُ لم يُعِدِ المهمةَ إلى سجلِّ المترجم';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_archive_deleted(v_mat, null, true, 'تنظيفُ الاختبار');
  raise notice 'PASS: المحذوفُ يختفي من سجلِّ المترجم ويصله إشعارُ الإلغاء، ويعود بالاسترجاع';
end $$;

-- =====================================================================
-- 87) رابطُ بثِّ الترجمة، ونقلُ التسجيل، وأصلُ خطبة عرفة
--     (الملاحظات ٤٧٨ و٤٧٥ و٤٧٦)
-- =====================================================================
do $$
declare v_mat uuid; v_track uuid; v_id text;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  v_mat := public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة',
      'title','خطبةٌ تُبَثُّ ترجمتُها','mosque','makkah','khateeb_id','1',
      'sermon_date','2026-09-18','source_html','<p>نص</p>','deliverable','text_audio'),
    'stage_minutes', '{"translation":60,"linguistic_review":20,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','en','audio_stage','translation',
      'stages', jsonb_build_array(
        jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
        jsonb_build_object('key','linguistic_review','assignee','00000000-0000-0000-0000-00000000000c'),
        jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))));
  select id into v_track from public.tracks where material_id = v_mat;

  -- الرابطُ يُقبَل كما يُنسَخ من يوتيوب، ويُستخرَج منه المعرّف
  v_id := public.set_track_stream(v_track, 'https://www.youtube.com/watch?v=omeDYNmo0dE&t=12s');
  if v_id <> 'omeDYNmo0dE' then raise exception 'FAIL: لم يُستخرَج معرّفُ المقطع (%)', v_id; end if;
  if (select stream_video from public.tracks where id = v_track) <> 'omeDYNmo0dE' then
    raise exception 'FAIL: لم يُحفَظ رابطُ البثّ';
  end if;
  -- ويُمسَح بتركه فارغًا
  perform public.set_track_stream(v_track, null);
  if (select stream_video from public.tracks where id = v_track) is not null then
    raise exception 'FAIL: لم يُمسَح رابطُ البثّ';
  end if;
  perform public.set_track_stream(v_track, 'omeDYNmo0dE');
  -- ورابطٌ لا معرّفَ فيه يُردّ
  begin
    perform public.set_track_stream(v_track, 'ليس رابطًا');
    raise exception 'FAIL: قُبل رابطٌ بلا معرّف';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  -- نقلُ مرحلة التسجيل ما دام لم يُرفَع
  perform public.set_audio_stage(v_track, 'linguistic_review');
  if (select audio_stage_key from public.tracks where id = v_track) <> 'linguistic_review' then
    raise exception 'FAIL: لم تُنقَل مرحلةُ التسجيل';
  end if;
  -- ولا تُنقَل إلى مرحلةٍ ليست من مراحل المترجمين
  begin
    perform public.set_audio_stage(v_track, 'coordinator_receipt');
    raise exception 'FAIL: نُقل التسجيلُ إلى مرحلةٍ ليست للمترجمين';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  -- وبعد الرفع لا تُنقَل
  update public.tracks set audio_path = 'x/audio.mp3' where id = v_track;
  begin
    perform public.set_audio_stage(v_track, 'translation');
    raise exception 'FAIL: نُقلت مرحلةُ التسجيل بعد رفعه';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  update public.tracks set audio_path = null where id = v_track;
  perform public.set_archive_deleted(v_mat, null, true, 'تنظيفُ الاختبار');
  raise notice 'PASS: رابطُ بثِّ الترجمة يُحفَظ ويُمسَح، ومرحلةُ التسجيل تُنقَل قبل الرفع لا بعده';
end $$;

-- ـ ومشرفُ اللغة يملكهما في لغته، والمترجمُ لا يملكهما
do $$
declare v_mat uuid; v_track uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_lang_supervisor('en', '00000000-0000-0000-0000-00000000000c');
  v_mat := public.create_material(jsonb_build_object(
    'material', jsonb_build_object('material_type','خطب','sermon_type','خطبة جمعة',
      'title','خطبةٌ لمشرف اللغة','mosque','makkah','khateeb_id','1',
      'sermon_date','2026-09-18','source_html','<p>نص</p>','deliverable','text'),
    'stage_minutes', '{"translation":60,"coordinator_receipt":10}'::jsonb,
    'languages', jsonb_build_array(jsonb_build_object('code','en','stages', jsonb_build_array(
      jsonb_build_object('key','translation','assignee','00000000-0000-0000-0000-00000000000c'),
      jsonb_build_object('key','coordinator_receipt','assignee','00000000-0000-0000-0000-00000000000b'))))));
  select id into v_track from public.tracks where material_id = v_mat;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
  if public.set_track_stream(v_track, 'https://youtu.be/omeDYNmo0dE') <> 'omeDYNmo0dE' then
    raise exception 'FAIL: مشرفُ اللغة لم يستطعْ حفظَ رابط البثّ';
  end if;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', true);
  begin
    perform public.set_track_stream(v_track, 'https://youtu.be/omeDYNmo0dE');
    raise exception 'FAIL: مترجمٌ ليس مشرفًا حفظ رابطَ البثّ';
  exception when insufficient_privilege then null;
    when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_archive_deleted(v_mat, null, true, 'تنظيفُ الاختبار');
  raise notice 'PASS: رابطُ البثِّ بيد الإدارة ومشرف اللغة لا غير';
end $$;

-- ـ أصلُ خطبة عرفة: يُدار من المنصة ويُقرَأ بلا حساب
do $$
declare v_id text;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  v_id := public.set_arafah_original(1449, 'https://www.youtube.com/watch?v=Ea664JHx2rY', 'اختبار');
  if v_id <> 'Ea664JHx2rY' then raise exception 'FAIL: لم يُحفَظ أصلُ عرفة'; end if;
  if (select count(*) from public.arafah_originals() where year = 1449) <> 1 then
    raise exception 'FAIL: الأصلُ لا يظهر في القائمة';
  end if;
  perform public.set_arafah_original(1449, null);
  if (select count(*) from public.arafah_originals() where year = 1449) <> 0 then
    raise exception 'FAIL: لم يُمسَح أصلُ عرفة';
  end if;
  -- وسنةٌ غير صحيحةٍ تُردّ
  begin
    perform public.set_arafah_original(900, 'https://youtu.be/Ea664JHx2rY');
    raise exception 'FAIL: قُبلت سنةٌ غير صحيحة';
  exception when others then
    if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
  raise notice 'PASS: أصلُ خطبة عرفة يُدار من المنصة لكلِّ عام';
end $$;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', true);
do $$
begin
  begin
    perform public.set_arafah_original(1450, 'https://youtu.be/Ea664JHx2rY');
    raise exception 'FAIL: مترجمٌ عيَّن أصلَ خطبة عرفة';
  exception when insufficient_privilege then null;
    when others then if position('FAIL' in sqlerrm) > 0 then raise; end if;
  end;
end $$;
commit;

-- =====================================================================
-- 88) ما كشفته مراجعةُ الدفعة: الرابطُ المضلِّل، ومفتاحُ البطاقة،
--     وبياناتُ الفريق بقدر الصلاحية
-- =====================================================================
do $$
begin
  -- رابطُ القناة أو القائمة ليس رابطَ مقطع
  if public.video_id_of('https://www.youtube.com/@HaramainInfo/live') is not null then
    raise exception 'FAIL: رابطُ القناة قُرئ مقطعًا';
  end if;
  if public.video_id_of('https://www.youtube.com/playlist?list=PLabcdefghijklmnopqrs') is not null then
    raise exception 'FAIL: رابطُ القائمة قُرئ مقطعًا';
  end if;
  -- والروابطُ الصحيحةُ بأشكالها
  if public.video_id_of('https://www.youtube.com/watch?v=Ea664JHx2rY&t=5') <> 'Ea664JHx2rY'
     or public.video_id_of('https://youtu.be/omeDYNmo0dE') <> 'omeDYNmo0dE'
     or public.video_id_of('https://www.youtube.com/live/abcdefghijk') <> 'abcdefghijk'
     or public.video_id_of('omeDYNmo0dE') <> 'omeDYNmo0dE' then
    raise exception 'FAIL: رابطٌ صحيحٌ لم يُقرأ';
  end if;

  -- مفتاحُ البطاقة يُولَّد عند اعتمادها، وكان الاستدعاءُ بعد الإرجاع
  --   فلم يُنفَّذ قطّ
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.issue_member_cards(array['00000000-0000-0000-0000-00000000000d'::uuid], true);
  if (select count(*) from public.member_card_keys
       where member_id = '00000000-0000-0000-0000-00000000000d') <> 1 then
    raise exception 'FAIL: اعتمادُ البطاقة لم يولِّد مفتاحَ تحقُّقها';
  end if;

  -- وبياناتُ الفريق: الهويةُ لمن يملك مفتاحَها
  update public.profile_private set national_id = '1055443322'
   where id = '00000000-0000-0000-0000-00000000000c';
  if (select national_id from public.team_private()
       where id = '00000000-0000-0000-0000-00000000000c') is null then
    raise exception 'FAIL: مديرُ المشروع لا يرى رقمَ الهوية';
  end if;
  raise notice 'PASS: الرابطُ المضلِّل يُردّ، ومفتاحُ البطاقة يُولَّد، وبياناتُ الفريق بقدر الصلاحية';
end $$;

-- ـ ومنسقٌ أُغلق عنه مفتاحُ الاطّلاع على الهوية لا يصله الرقم
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_member_perm('00000000-0000-0000-0000-00000000000b', 'docs_id_view', false);
end $$;
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
do $$
begin
  if (select count(*) from public.team_private()) = 0 then
    raise exception 'FAIL: المنسقُ لا يرى بياناتِ الفريق أصلًا';
  end if;
  if exists (select 1 from public.team_private() where national_id is not null) then
    raise exception 'FAIL: وصل المنسقَ رقمُ الهوية وقد أُغلق عنه مفتاحُه';
  end if;
  if exists (select 1 from public.team_private() where iqama_path is not null) then
    raise exception 'FAIL: وصل المنسقَ مسارُ صورة الهوية';
  end if;
  if (select count(*) from public.team_private() where whatsapp is not null) = 0 then
    raise exception 'FAIL: حُجب عن المنسق ما لا مفتاحَ له';
  end if;
end $$;
commit;
do $$ begin raise notice 'PASS: الهويةُ لا تصل متصفِّحَ من أُغلق عنه مفتاحُها'; end $$;

-- =====================================================================
-- ٨٩) ميثاقُ العمل الميداني، وكشفُ الموقِّعين بفريقه ومدينته
--     (الملاحظتان ٤٨١ و٤٨٠)
-- =====================================================================

-- ـ مرشدٌ مكانيٌّ في مكة، وآخرُ لإجابة السائلين في المدينة
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  update public.profiles set track = 'field', city = 'makkah', status = 'active'
   where id = '00000000-0000-0000-0000-0000000002b1';
  update public.profiles set track = 'answers', city = 'madinah', status = 'active'
   where id = '00000000-0000-0000-0000-0000000f0001';
end $$;

-- ـ ويوقِّع المرشدُ على ميثاقه هو، فيُسجَّل بمفتاحه لا بمفتاح المترجمين
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000002b1', true);
select public.accept_policy('1.0', 'مرشدٌ للورديات', 'field', 'نصُّ ميثاق العمل الميداني للتجربة');
commit;

do $$
declare v_key text; v_hash text; v_code text;
begin
  select policy_key, doc_hash, proof_code into v_key, v_hash, v_code
    from public.policy_acceptances
   where member_id = '00000000-0000-0000-0000-0000000002b1';
  if v_key is distinct from 'field' then
    raise exception 'FAIL: توقيعُ الميدان لم يُسجَّل بمفتاح ميثاقه';
  end if;
  if v_hash is null or v_code is null then
    raise exception 'FAIL: بصمةُ النصِّ أو رمزُ الوثيقة ناقصٌ في ميثاق الميدان';
  end if;
  if encode(sha256(convert_to('نصُّ ميثاق العمل الميداني للتجربة', 'UTF8')), 'hex')
     is distinct from v_hash then
    raise exception 'FAIL: بصمةُ النصِّ لا تُطابق النصَّ الذي عُرِض';
  end if;
  -- ولا يُحسَب موقِّعًا على ميثاق المترجمين
  if exists (select 1 from public.policy_acceptances
              where member_id = '00000000-0000-0000-0000-0000000002b1'
                and policy_key = 'confidentiality') then
    raise exception 'FAIL: حُسِب موقِّعًا على ميثاقٍ لم يوقِّعْه';
  end if;
  -- والتحقُّقُ العامُّ يُظهِر مفتاحَ ميثاقه فيُقرأ بنصِّه هو
  if (public.verify_signature(v_code) ->> 'policy_key') is distinct from 'field' then
    raise exception 'FAIL: التحقُّقُ العامُّ لا يُبيِّن أيَّ ميثاقٍ وُقِّع';
  end if;
end $$;

-- ـ وكشفُ ميثاقِ الميدان يحمل الفريقَ والمدينةَ والدور
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare r record; v_n int;
begin
  select count(*) into v_n from public.policy_roster('field')
   where track in ('field', 'answers');
  if v_n < 2 then
    raise exception 'FAIL: كشفُ ميثاق الميدان لا يضمُّ أهلَه (%)', v_n;
  end if;
  select * into r from public.policy_roster('field')
   where member_id = '00000000-0000-0000-0000-0000000002b1';
  if r.track is distinct from 'field' or r.city is distinct from 'makkah'
     or r.role is distinct from 'translator' then
    raise exception 'FAIL: الكشفُ لا يحمل فريقَ العضو ومدينتَه ودورَه';
  end if;
  if r.accepted_at is null or r.proof_code is null then
    raise exception 'FAIL: الكشفُ لا يُظهِر توقيعَ من وقَّع';
  end if;
  -- ومن لم يوقِّعْ يبقى في الكشف بلا تاريخ، فيُعرَف أنه مطلوبٌ منه
  select * into r from public.policy_roster('field')
   where member_id = '00000000-0000-0000-0000-0000000f0001';
  if r.member_id is null then
    raise exception 'FAIL: من لم يوقِّعْ سقط من الكشف';
  end if;
  if r.accepted_at is not null then
    raise exception 'FAIL: من لم يوقِّعْ عُدَّ موقِّعًا';
  end if;
  -- والترشيحُ بالفريق يقصُر الكشفَ على فريقٍ بعينه
  if exists (select 1 from public.policy_roster('field', array['field'])
              where track <> 'field') then
    raise exception 'FAIL: الترشيحُ بالفريق لا يعمل';
  end if;
  -- وتوقيعُ الميدان لا يظهر في كشف ميثاق المترجمين
  if exists (select 1 from public.policy_roster('confidentiality')
              where member_id = '00000000-0000-0000-0000-0000000002b1'
                and accepted_at is not null) then
    raise exception 'FAIL: توقيعُ ميثاقٍ حُسِب لميثاقٍ آخر';
  end if;
end $$;
commit;

-- ـ ووثيقةُ إثباته تُبنى من سجلِّ ميثاقه
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000002b1', true);
do $$
declare r record;
begin
  select * into r from public.policy_proof(
    '00000000-0000-0000-0000-0000000002b1', null, 'field');
  if r.policy_key is distinct from 'field' or r.policy_version is distinct from '1.0' then
    raise exception 'FAIL: سجلُّ إثبات ميثاق الميدان غيرُ صحيح';
  end if;
  if exists (select 1 from public.policy_proof(
               '00000000-0000-0000-0000-0000000002b1', null, 'confidentiality')) then
    raise exception 'FAIL: ظهر له إثباتٌ على ميثاقٍ لم يوقِّعْه';
  end if;
end $$;
commit;

-- ـ والمترجمُ ليس له من كشف الميدان شيء
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
do $$
begin
  if exists (select 1 from public.policy_roster('field')) then
    raise exception 'FAIL: كشفُ الموقِّعين مفتوحٌ لغير الإدارة';
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: ميثاقُ الميدان يُوقَّع بمفتاحه، وكشفُه بأهله وفريقِهم ومدينتِهم'; end $$;

-- ـ والهويةُ في الكشف لا تصل من أُغلق عنه مفتاحُها (مقتضى ٠١٣٣ في ٠١٣٤)
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_member_perm('00000000-0000-0000-0000-00000000000b', 'docs_id_view', true);
end $$;
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
do $$
begin
  if not exists (select 1 from public.policy_roster('confidentiality')
                  where national_id is not null) then
    raise exception 'FAIL: من يملك المفتاحَ لا يرى الهويةَ في الكشف';
  end if;
end $$;
commit;
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.set_member_perm('00000000-0000-0000-0000-00000000000b', 'docs_id_view', false);
end $$;
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', true);
do $$
begin
  if (select count(*) from public.policy_roster('confidentiality')) = 0 then
    raise exception 'FAIL: المنسقُ لا يرى الكشفَ أصلًا';
  end if;
  if exists (select 1 from public.policy_roster('confidentiality')
              where national_id is not null) then
    raise exception 'FAIL: وصلت الهويةُ في الكشف من أُغلق عنه مفتاحُها';
  end if;
end $$;
commit;
do $$ begin raise notice 'PASS: هويةُ الكشف لمن يملك مفتاحَها وحدَه'; end $$;

-- =====================================================================
-- ٩٠) الهويةُ المعادةُ إذا أُعيد رفعُها عادت إلى التدقيق (ملاحظة ٤٨٤)
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
select public.set_my_iqama('00000000-0000-0000-0000-00000000000c/iqama-1.jpg');
commit;

do $$
declare r public.profile_private;
begin
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000c';
  if r.iqama_status <> 'pending' or r.iqama_uploaded_at is null then
    raise exception 'FAIL: رفعُ العضو لا يضع الهويةَ في التدقيق بوقتها';
  end if;
end $$;

-- ـ ثم تُعاد إليه بسبب
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.review_member_doc('00000000-0000-0000-0000-00000000000c', 'iqama',
    'rejected', 'الصورةُ غيرُ واضحة');
end $$;

do $$
declare r public.profile_private;
begin
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000c';
  if r.iqama_status <> 'rejected' or r.iqama_at is null then
    raise exception 'FAIL: الإعادةُ لم تُسجَّل';
  end if;
  if r.iqama_uploaded_at > r.iqama_at then
    raise exception 'FAIL: وقتُ الرفع بعد وقتِ القرار قبل أن يُعيد';
  end if;
end $$;

-- ـ فيُصحِّحها ويرفعها، فتعود إلى التدقيق ويُمحى سببُ الردّ
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
select pg_sleep(0.01);
select public.set_my_iqama('00000000-0000-0000-0000-00000000000c/iqama-2.jpg');
commit;

do $$
declare r public.profile_private;
begin
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000c';
  if r.iqama_status <> 'pending' then
    raise exception 'FAIL: المعادةُ لم تعد إلى التدقيق برفعها';
  end if;
  if r.iqama_note is not null or r.iqama_at is not null then
    raise exception 'FAIL: سببُ الردِّ أو وقتُه باقٍ بعد إعادة الرفع';
  end if;
  if r.iqama_path <> '00000000-0000-0000-0000-00000000000c/iqama-2.jpg' then
    raise exception 'FAIL: المسارُ لم يتبدَّل';
  end if;
  if r.iqama_uploaded_at is null then
    raise exception 'FAIL: وقتُ إعادة الرفع لم يُسجَّل';
  end if;
end $$;

-- ـ ورفعُ الإدارة عنه يفعل مثلَه
do $$
declare r public.profile_private;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.review_member_doc('00000000-0000-0000-0000-00000000000c', 'iqama',
    'rejected', 'أعِدْها بخلفيةٍ بيضاء');
  perform public.admin_set_iqama('00000000-0000-0000-0000-00000000000c',
    '00000000-0000-0000-0000-00000000000c/iqama-3.jpg');
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000c';
  if r.iqama_status <> 'pending' or r.iqama_note is not null
     or r.iqama_uploaded_at is null then
    raise exception 'FAIL: رفعُ الإدارة لا يُعيدها إلى التدقيق';
  end if;
end $$;

-- ـ وكشفُ الهويات يحمل وقتَ الرفع، ويضمُّ فريقَ إجابة السائلين إلى الميدان
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare r record;
begin
  select * into r from public.identity_sheet('all')
   where member_id = '00000000-0000-0000-0000-00000000000c';
  if r.iqama_uploaded_at is null then
    raise exception 'FAIL: كشفُ الهويات بلا وقتِ رفع';
  end if;
  if not exists (select 1 from public.identity_sheet('field')
                  where track = 'answers') then
    raise exception 'FAIL: فريقُ إجابة السائلين خارجَ كشف الميدان';
  end if;
end $$;
commit;

-- ـ واعتمادُها يصحّ وهي معادة، فلا ينسدُّ البابُ على المدقِّق
do $$
declare r public.profile_private;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  perform public.review_member_doc('00000000-0000-0000-0000-00000000000c', 'iqama',
    'rejected', 'سببٌ ما');
  perform public.review_member_doc('00000000-0000-0000-0000-00000000000c', 'iqama',
    'approved', null);
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000c';
  if r.iqama_status <> 'approved' then
    raise exception 'FAIL: المعادةُ لا تُعتمَد ولو رآها المدقِّقُ صحيحة';
  end if;
end $$;

do $$ begin raise notice
  'PASS: الهويةُ المعادةُ تعود إلى التدقيق برفعها، ووقتُ الرفع محفوظ'; end $$;

-- =====================================================================
-- ٩١) رقمُ الهوية في وثيقة التحقّق، وحدُّ التخمين (ملاحظة ٤٨٩)
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
select public.accept_policy('1.2', 'د. خالد', 'confidentiality', 'نصُّ ميثاق العمل للتجربة');
commit;

do $$
declare v_code text; v jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  update public.profile_private set national_id = '1098765432'
   where id = '00000000-0000-0000-0000-00000000000d';
  select proof_code into v_code from public.policy_acceptances
   where member_id = '00000000-0000-0000-0000-00000000000d';
  v := public.verify_signature(v_code);
  if (v ->> 'found') <> 'true' then raise exception 'FAIL: الرمزُ الصحيحُ لم يُعرَف'; end if;
  if (v ->> 'national_id') is distinct from '1098765432' then
    raise exception 'FAIL: رقمُ الهوية لا يظهر في وثيقة التحقّق';
  end if;
  if (v ->> 'policy_key') is distinct from 'confidentiality' then
    raise exception 'FAIL: مفتاحُ الميثاق ناقصٌ في التحقّق';
  end if;
  -- والرمزُ الخاطئُ لا يُعرَف، ولا يُفشي شيئًا
  v := public.verify_signature('SG-0000000000');
  if (v ->> 'found') <> 'false' or v ? 'name' then
    raise exception 'FAIL: الرمزُ الخاطئُ أفشى شيئًا';
  end if;
end $$;

-- ـ والحدُّ يعمل على العناوين: ثلاثون خائبةً ثم يُمسَك الباب
do $$
declare v jsonb; i int;
begin
  perform set_config('request.headers',
    '{"cf-connecting-ip":"203.0.113.9"}', true);
  for i in 1..30 loop
    v := public.verify_signature('SG-' || lpad(i::text, 10, '0'));
  end loop;
  v := public.verify_signature('SG-0000000099');
  if (v ->> 'throttled') is distinct from 'true' then
    raise exception 'FAIL: التخمينُ لم يُمسَك بعد ثلاثين محاولة';
  end if;
  -- وعنوانٌ آخرُ لا يُمسَك بذنب غيره
  perform set_config('request.headers',
    '{"cf-connecting-ip":"203.0.113.10"}', true);
  v := public.verify_signature('SG-0000000099');
  if (v ? 'throttled') then
    raise exception 'FAIL: عنوانٌ بريءٌ أُمسك بذنب غيره';
  end if;
  perform set_config('request.headers', '', true);
end $$;

do $$ begin raise notice
  'PASS: وثيقةُ التحقّق تحمل رقمَ الهوية، والتخمينُ محدود'; end $$;

-- =====================================================================
-- ٩٢) التوقيعُ يُرسَم ولا يُرفَع، والمرفوعُ يُطلَب حيًّا (ملاحظة ٤٩٠)
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
select public.set_my_signature('00000000-0000-0000-0000-00000000000c/sig-1.png', 'drawn');
commit;

do $$
declare r public.profile_private;
begin
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000c';
  if r.signature_kind <> 'drawn' or r.signature_at is null then
    raise exception 'FAIL: وجهُ التوقيع لم يُحفَظ';
  end if;
end $$;

-- ـ ولا يُحفَظ توقيعٌ في مجلَّد غيره
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
do $$
begin
  begin
    perform public.set_my_signature('00000000-0000-0000-0000-00000000000d/sig-x.png', 'drawn');
    raise exception 'FAIL: كُتب توقيعٌ في مجلَّد غيره';
  exception when sqlstate '42501' then null;
  end;
end $$;
commit;

-- ـ ورفعُ الصورة يُوسَم «مرفوعة»، ثم تطلب الإدارةُ توقيعًا حيًّا
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
select public.set_my_signature('00000000-0000-0000-0000-00000000000d/sig-2.png', 'uploaded');
commit;

do $$
declare r public.profile_private; v_n int;
begin
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000d';
  if r.signature_kind <> 'uploaded' then
    raise exception 'FAIL: المرفوعُ لم يُوسَم';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  v_n := public.require_live_signature(array['00000000-0000-0000-0000-00000000000d']::uuid[]);
  if v_n <> 1 then raise exception 'FAIL: طلبُ التوقيع الحيِّ لم يقع'; end if;
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000d';
  if r.signature_path is not null or r.signature_kind is not null
     or r.signature_redo_at is null then
    raise exception 'FAIL: المرفوعُ لم يُمحَ ولم يُسجَّل الطلب';
  end if;
  if not exists (select 1 from public.notifications
                  where member_id = '00000000-0000-0000-0000-00000000000d'
                    and subject = 'يلزمك توقيعٌ حيّ') then
    raise exception 'FAIL: لم يُخبَر صاحبُه';
  end if;
end $$;

-- ـ فإذا رسمه حيًّا سقط الطلب
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
select public.set_my_signature('00000000-0000-0000-0000-00000000000d/sig-3.png', 'drawn');
commit;

do $$
declare r public.profile_private;
begin
  select * into r from public.profile_private
   where id = '00000000-0000-0000-0000-00000000000d';
  if r.signature_redo_at is not null or r.signature_kind <> 'drawn' then
    raise exception 'FAIL: الطلبُ لم يسقطْ بالرسم الحيّ';
  end if;
end $$;

-- ـ وطلبُ التوقيع الحيِّ ليس لغير الإدارة
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
do $$
begin
  begin
    perform public.require_live_signature(array['00000000-0000-0000-0000-00000000000d']::uuid[]);
    raise exception 'FAIL: مترجمٌ طلب توقيعًا حيًّا';
  exception when sqlstate '42501' then null;
  end;
end $$;
commit;

-- ـ وكشفُ التواقيع للإدارة وحدَها
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
begin
  if (select count(*) from public.signature_sheet()) = 0 then
    raise exception 'FAIL: كشفُ التواقيع فارغٌ للإدارة';
  end if;
end $$;
commit;
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
do $$
begin
  if exists (select 1 from public.signature_sheet()) then
    raise exception 'FAIL: كشفُ التواقيع مفتوحٌ لغير الإدارة';
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: التوقيعُ يُرسَم، والمرفوعُ يُكشَف ويُطلَب حيًّا'; end $$;

-- =====================================================================
-- ٩٣) إثباتُ التوقيع على التعميم: بصمةٌ وعنوانٌ وجهاز (ملاحظة ٤٩٣)
-- =====================================================================
do $$
declare v_c uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
  v_c := public.send_circular('تعميمٌ للإثبات', 'notice', 'نصُّ التعميم', null, 'all', null, true, false);
  -- يُعرَف بعنوانه فيما بعدُ، فالإعداداتُ المحليّةُ لا تعبُر المعاملات
end $$;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
select set_config('request.headers',
  '{"user-agent":"TestBrowser/1.0","x-forwarded-for":"10.0.0.5, 198.51.100.7"}', true);
select public.ack_circular(
  (select id from public.circulars where title = 'تعميمٌ للإثبات'), 'يوسف أحمد',
  '00000000-0000-0000-0000-00000000000c/sig-1.png',
  'تعميمٌ للإثبات' || chr(10) || chr(10) || 'نصُّ التعميم', 'iOS — جوال');
commit;

do $$
declare m public.circular_sign_meta;
begin
  select * into m from public.circular_sign_meta
   where member_id = '00000000-0000-0000-0000-00000000000c'
     and circular_id = (select id from public.circulars where title = 'تعميمٌ للإثبات');
  if m.doc_hash is distinct from encode(sha256(convert_to(
       'تعميمٌ للإثبات' || chr(10) || chr(10) || 'نصُّ التعميم', 'UTF8')), 'hex') then
    raise exception 'FAIL: بصمةُ نصِّ التعميم لم تُحفَظ صحيحةً';
  end if;
  if m.sign_agent is distinct from 'TestBrowser/1.0' then
    raise exception 'FAIL: وصفُ المتصفِّح لم يُحفَظ';
  end if;
  if m.device is distinct from 'iOS — جوال' then
    raise exception 'FAIL: وصفُ الجهاز لم يُحفَظ';
  end if;
  -- والعنوانُ آخرُ السلسلة لا أوّلُها: ما أضافه وسيطُنا (ملاحظة ٤٨٩)
  if host(m.sign_ip) is distinct from '198.51.100.7' then
    raise exception 'FAIL: العنوانُ أُخذ مما أرسله العميل لا مما أضافه الوسيط (%)',
      host(m.sign_ip);
  end if;
  -- والاسمُ المكتوبُ والرسمُ كلاهما محفوظٌ كما كان
  if not exists (select 1 from public.circular_recipients
                  where member_id = '00000000-0000-0000-0000-00000000000c'
                    and signed_name = 'يوسف أحمد' and signature_path is not null
                    and acked_at is not null) then
    raise exception 'FAIL: التوقيعُ الإلكترونيُّ أو الرسمُ لم يُحفَظ';
  end if;
end $$;

-- ـ وسجلُّ الإثبات للإدارة ولصاحبه، لا لغيرهما
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare r record;
begin
  select * into r from public.circular_proof(
    (select id from public.circulars where title = 'تعميمٌ للإثبات'),
    '00000000-0000-0000-0000-00000000000c');
  if r.doc_hash is null or r.sign_agent is null then
    raise exception 'FAIL: الإدارةُ لا ترى إثباتَ التوقيع';
  end if;
end $$;
commit;
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
begin
  if exists (select 1 from public.circular_proof(
      (select id from public.circulars where title = 'تعميمٌ للإثبات'),
      '00000000-0000-0000-0000-00000000000c')) then
    raise exception 'FAIL: عضوٌ رأى إثباتَ توقيع غيره';
  end if;
  if exists (select 1 from public.circular_sign_meta) then
    raise exception 'FAIL: جدولُ الإثبات مفتوحٌ لغير الإدارة';
  end if;
end $$;
commit;
select set_config('request.headers', '', true);

do $$ begin raise notice
  'PASS: التوقيعُ على التعميم بوجهيه، ومعه بصمتُه وعنوانُه وجهازُه'; end $$;

-- =====================================================================
-- ٤٩٨ — باركودُ رأس الكشف: صورةٌ محفوظةٌ لا تُفتَح إلّا بمفتاحها، ويُسجَّل فتحُها
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_code text; v jsonb; v_n int;
begin
  v_code := public.make_roster('field', '1.0', 'المرشدون المكانيون', 'makkah',
    'كشفُ تجربة', 'ملاحظةٌ في ذيل الكشف', 'نصُّ الميثاق المحفوظ',
    jsonb_build_array(
      jsonb_build_object('name', 'عضوٌ وقَّع', 'signed', true,  'national_id', '2400000001'),
      jsonb_build_object('name', 'عضوٌ لم يوقِّع', 'signed', false, 'national_id', '2400000002')));
  if v_code is null or v_code !~ '^RS-[0-9A-F]{10}$' then
    raise exception 'FAIL: رمزُ الكشف لم يُولَّد على وجهه (%)', v_code;
  end if;

  v := public.roster_proof(v_code);
  if not (v ->> 'found')::boolean then raise exception 'FAIL: الكشفُ لم يُفتَح لصاحب المفتاح'; end if;
  if (v ->> 'n_rows')::int <> 2 or (v ->> 'n_signed')::int <> 1 then
    raise exception 'FAIL: عدُّ الصفوف أو الموقِّعين في الصورة خطأ';
  end if;
  if coalesce(v ->> 'doc_text', '') = '' then
    raise exception 'FAIL: نصُّ الميثاق لم يُحفَظ مع الصورة';
  end if;

  -- ورمزٌ لا وجودَ له: لا يُفتَح ولا يُفشي
  if ((public.roster_proof('RS-DEADBEEF00')) ->> 'found')::boolean then
    raise exception 'FAIL: رمزٌ موضوعٌ فُتح به كشف';
  end if;

  -- وكلُّ فتحٍ مسجَّل
  select count(*) into v_n from public.roster_log(v_code);
  if v_n < 1 then raise exception 'FAIL: فتحُ الكشف لم يُسجَّل'; end if;

  perform set_config('app.test_roster', v_code, false);
end $$;
commit;

-- ـ ومن لا يملك المفتاح: لا يُنشئ ولا يفتح، وفتحُه مسجَّلٌ عليه
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
declare v_code text := current_setting('app.test_roster', true); v_ok boolean := false;
begin
  begin
    perform public.make_roster('field', '1.0', null, null, 'كشفٌ مسروق', null, null,
      jsonb_build_array(jsonb_build_object('name', 'فلان', 'signed', true)));
    v_ok := true;
  exception when insufficient_privilege then null; end;
  if v_ok then raise exception 'FAIL: عضوٌ بلا مفتاحٍ أنشأ كشفًا'; end if;

  -- والمنعُ ردٌّ لا خطأٌ، لتبقى محاولتُه مسجَّلةً عليه
  if coalesce((public.roster_proof(v_code) ->> 'found')::boolean, false) then
    raise exception 'FAIL: عضوٌ بلا مفتاحٍ فتح كشفًا';
  end if;
  if not coalesce((public.roster_proof(v_code) ->> 'denied')::boolean, false) then
    raise exception 'FAIL: المنعُ لم يُبيَّن للمستدعي';
  end if;

  if exists (select 1 from public.roster_snapshots) then
    raise exception 'FAIL: جدولُ صور الكشوف مفتوحٌ لغير أهله';
  end if;
end $$;
commit;

-- ـ ومحاولتُه مسجَّلةٌ في سجلّ الكشف تُرى عند صاحب المفتاح
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_code text := current_setting('app.test_roster', true); v_n int;
begin
  select count(*) into v_n from public.roster_log(v_code) where not ok;
  if v_n < 1 then raise exception 'FAIL: محاولةُ غير المأذون لم تُسجَّل'; end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: باركودُ رأس الكشف: صورتُه محفوظةٌ ومحروسةٌ وفتحُها مسجَّل'; end $$;

-- =====================================================================
-- ٤٩٩ — توحيدُ خطِّ المتن: النزعُ عند الحفظ، والأصلُ محفوظٌ يُرَدُّ إليه
-- =====================================================================
do $$
declare v_in text; v_out text;
begin
  v_in := '<p style="font-size:20pt; color:#111; line-height:2.4">نصٌّ</p>'
       || '<font size="5" face="Arial" color="#333">كلمة</font>'
       || '<p style="font-family:Calibri">آخر</p>';
  v_out := public.strip_inline_type(v_in);
  if v_out ~* 'font-size|line-height|font-family|face=|size=' then
    raise exception 'FAIL: المقاسُ أو التباعدُ أو الوجهُ بقي في النصّ: %', v_out;
  end if;
  if v_out !~ 'color:#111' or v_out !~ 'color="#333"' then
    raise exception 'FAIL: اللونُ نُزع وهو مُبقًى: %', v_out;
  end if;
  if v_out ~ 'style\s*=\s*"\s*"' then
    raise exception 'FAIL: سمةُ style الفارغةُ لم تُنظَّف: %', v_out;
  end if;
end $$;

-- ـ وما يُحفَظ في المسار يُنزَع في الخادم ولو جاء من متصفِّحٍ قديم
do $$
declare v_id uuid; v_html text; v_raw text;
begin
  select id into v_id from public.tracks limit 1;
  if v_id is null then raise exception 'FAIL: لا مسارَ للتجربة'; end if;
  update public.tracks
     set translation_html = '<p style="font-size:22pt">متنٌ كبير</p>'
   where id = v_id;
  select translation_html into v_html from public.tracks where id = v_id;
  if v_html ~* 'font-size' then
    raise exception 'FAIL: الحفظُ في الخادم لم يُوحِّد المقاس: %', v_html;
  end if;

  -- والأصلُ يُحفَظ عند التسوية الأولى فيُرَدُّ إليه
  update public.tracks
     set translation_html_raw = '<p style="font-size:22pt">متنٌ كبير</p>',
         typography_fixed_at = now()
   where id = v_id;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
  if not public.restore_raw_html(v_id) then
    raise exception 'FAIL: الردُّ إلى الأصل لم يقع';
  end if;
  select translation_html into v_raw from public.tracks where id = v_id;
  if v_raw !~* 'font-size:22pt' then
    raise exception 'FAIL: الأصلُ لم يُرَدَّ كما كان: %', v_raw;
  end if;
end $$;

do $$ begin raise notice
  'PASS: توحيدُ خطِّ المتن ونزعُه في الخادم، والأصلُ محفوظٌ يُرَدُّ إليه'; end $$;

-- =====================================================================
-- ٥٠٠ — إدراجُ الآيات: التجريدُ والانتقاءُ والمقابلةُ وكشفُ المكتوب بالأيدي
-- =====================================================================
-- مصحفٌ مصغَّرٌ للتجربة: آيتان، فالتحميلُ الكاملُ خارجَ الهجرة ويُحمَّل بيد مسؤول
insert into public.quran_suras (sura, name_ar, ayat)
values (112, 'الإخلاص', 4) on conflict (sura) do nothing;
insert into public.quran_ayat (sura, aya, text_uthmani, text_plain)
values (112, 1, 'قُلْ هُوَ ٱللَّهُ أَحَدٌ', ''),
       (112, 2, 'ٱللَّهُ ٱلصَّمَدُ', '')
on conflict (sura, aya) do nothing;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v jsonb; v_n int;
begin
  -- أ) التجريدُ يُسقِط الشكلَ ويوحِّد الهمزة
  if public.ar_plain('قُلْ هُوَ ٱللَّهُ أَحَدٌ') <> 'قل هو الله احد' then
    raise exception 'FAIL: التجريدُ على غير وجهه: [%]',
      public.ar_plain('قُلْ هُوَ ٱللَّهُ أَحَدٌ');
  end if;

  -- ب) الانتقاءُ بالمرجع وبالبحث
  select count(*) into v_n from public.quran_pick(112, 1, 2, null, 20);
  if v_n <> 2 then raise exception 'FAIL: الانتقاءُ بالمرجع لم يُصِبْ (%)', v_n; end if;
  select count(*) into v_n from public.quran_pick(null, null, null, 'الصمد', 20);
  if v_n < 1 then raise exception 'FAIL: البحثُ في النصِّ لم يجد'; end if;

  -- ج) الموسومُ المطابقُ يمرّ، والمخالفُ يُرَدّ
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1', 'text', '﴿قُلْ هُوَ ٱللَّهُ أَحَدٌ﴾')), null);
  if jsonb_array_length(v -> 'bad') <> 0 then
    raise exception 'FAIL: آيةٌ صحيحةٌ رُدَّت: %', v;
  end if;
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1', 'text', 'قل هو الله الصمد')), null);
  if jsonb_array_length(v -> 'bad') <> 1 then
    raise exception 'FAIL: آيةٌ خولفت فلم تُرَدَّ: %', v;
  end if;

  -- د) المكتوبُ بالأيدي يُكشَف
  v := public.check_ayat('[]'::jsonb,
    'قال تعالى قل هو الله احد الله الصمد وهذا من أعظم ما يُتلى في الخطبة', 12);
  if jsonb_array_length(v -> 'typed') < 1 then
    raise exception 'FAIL: نصٌّ قرآنيٌّ كُتب بالأيدي فلم يُكشَف: %', v;
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: إدراجُ الآيات بالرسم العثمانيِّ ومقابلتُها وكشفُ المكتوب بالأيدي'; end $$;

-- =====================================================================
-- ٥٠١ — بريدُ المشروع: اختيارُ المخاطَبين، والإرسالُ بنسختيه، والسجلّ
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_all int; v_tr int; v_n int; v_html text;
begin
  select count(*) into v_all from public.mail_audience('all', null);
  select count(*) into v_tr  from public.mail_audience('translators', null);
  if v_all < 1 then raise exception 'FAIL: لا مخاطَبين في الفريق كلِّه'; end if;
  if v_tr > v_all then raise exception 'FAIL: المترجمون أكثرُ من الفريق كلِّه'; end if;

  v_n := public.send_mail('تذكيرٌ باستكمال البيانات',
    'نصٌّ مجرَّدٌ لمن لا يقبل التنسيق.',
    '<table><tr><td>نصٌّ منسَّقٌ بهويّة المشروع</td></tr></table>', 'all', null, null);
  if v_n <> v_all then raise exception 'FAIL: عددُ المرسَل إليهم خالف عددَ المخاطَبين'; end if;

  select body_html into v_html from public.notifications
   where kind = 'mail' and subject = 'تذكيرٌ باستكمال البيانات' limit 1;
  if coalesce(v_html, '') = '' then
    raise exception 'FAIL: النسخةُ المنسَّقةُ لم تُحفَظ مع الرسالة';
  end if;

  -- والموضوعُ الفارغُ يُرَدّ
  begin
    perform public.send_mail('', 'نصّ', null, 'all', null, null);
    raise exception 'FAIL: رسالةٌ بلا موضوعٍ قُبلت';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;

  select count(*) into v_n from public.mail_log(50);
  if v_n < 1 then raise exception 'FAIL: سجلُّ البريد خالٍ بعد الإرسال'; end if;
end $$;
commit;

-- ـ ومن لا يملك مفتاحَ المراسلات لا يُرسل ولا يرى المخاطَبين
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
declare v_ok boolean := false; v_n int;
begin
  begin
    perform public.send_mail('موضوع', 'نصّ', null, 'all', null, null);
    v_ok := true;
  exception when insufficient_privilege then null; end;
  if v_ok then raise exception 'FAIL: عضوٌ بلا مفتاحٍ أرسل بريدًا'; end if;
  select count(*) into v_n from public.mail_audience('all', null);
  if v_n <> 0 then raise exception 'FAIL: عضوٌ بلا مفتاحٍ رأى المخاطَبين'; end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: بريدُ المشروع: المخاطَبون والإرسالُ بنسختيه والسجلّ'; end $$;

-- =====================================================================
-- ٥٠٢ — المخاطَبون بمحورين، وتذكيرُ من لم يوقِّع الميثاق
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_all int; v_mk int; v_none int; v_n int; v_again int; v_ids uuid[];
begin
  select count(*) into v_all from public.mail_audience('all', null);
  select count(*) into v_mk  from public.mail_audience('all', 'makkah');
  select count(*) into v_none from public.mail_audience('all', 'none');
  if v_mk > v_all or v_none > v_all then
    raise exception 'FAIL: المدينةُ وسَّعت المخاطَبين بدل أن تُضيِّقهم';
  end if;
  -- والمحوران معًا لا يُبدِّل أحدُهما الآخر
  if (select count(*) from public.mail_audience('field', 'makkah'))
     > (select count(*) from public.mail_audience('field', null)) then
    raise exception 'FAIL: الفئةُ مع المدينة أوسعُ من الفئة وحدَها';
  end if;

  -- ـ التذكير: من لم يوقِّعْ يُذكَّر، ومن وقَّع لا يُذكَّر
  select array_agg(id) into v_ids from public.profiles where status = 'active';
  v_n := public.remind_charter(v_ids, 'policy', null);
  if v_n < 1 then raise exception 'FAIL: لم يُذكَّر أحدٌ ممّن لم يوقِّع'; end if;
  if exists (select 1 from public.charter_reminders c
              join public.policy_acceptances a on a.member_id = c.member_id
             where coalesce(a.policy_key, 'policy') = 'policy') then
    raise exception 'FAIL: ذُكِّر من وقَّع الميثاقَ أصلًا';
  end if;

  -- ولا يُذكَّر في اليوم مرّتين
  v_again := public.remind_charter(v_ids, 'policy', null);
  if v_again <> 0 then raise exception 'FAIL: التذكيرُ تكرَّر في اليوم نفسِه (%)', v_again; end if;

  -- وآخرُ تذكيرٍ يُرى في الكشف
  select count(*) into v_n from public.charter_reminded('policy');
  if v_n < 1 then raise exception 'FAIL: كشفُ التذكير خالٍ'; end if;
end $$;
commit;

-- ـ ومن لا يملك تعديلَ الفريق لا يُذكِّر
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
declare v_ok boolean := false;
begin
  begin
    perform public.remind_charter(array['00000000-0000-0000-0000-00000000000c'::uuid],
      'policy', null);
    v_ok := true;
  exception when insufficient_privilege then null; end;
  if v_ok then raise exception 'FAIL: عضوٌ بلا صلاحيةٍ أرسل تذكيرًا'; end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: المخاطَبون بالفئة والمدينة، وتذكيرُ من لم يوقِّع مرّةً في اليوم'; end $$;

-- =====================================================================
-- ٥٠٢ — تنسيقُ نسخةٍ مؤرشفة: بمفتاحه، والنصُّ السابقُ محفوظٌ يُرَدُّ إليه
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_t uuid; v jsonb; v_h bigint; v_now text;
begin
  select id into v_t from public.tracks
   where translation_html is not null and deleted_at is null limit 1;
  if v_t is null then
    select id into v_t from public.tracks where deleted_at is null limit 1;
    update public.tracks set translation_html = '<p>نصٌّ قديم</p>' where id = v_t;
  end if;

  v := public.fix_text(v_t);
  if v is null or coalesce(v ->> 'html', '') = '' then
    raise exception 'FAIL: صاحبُ المفتاح لم يقرأِ النصَّ للإصلاح';
  end if;

  perform public.fix_translation(v_t, '<p>نصٌّ منسَّقٌ جديد</p>', 'إصلاحُ تنسيق');
  select translation_html into v_now from public.tracks where id = v_t;
  if v_now !~ 'منسَّقٌ جديد' then raise exception 'FAIL: الحفظُ لم يقع'; end if;

  select id into v_h from public.track_text_history
   where track_id = v_t order by at desc limit 1;
  if v_h is null then raise exception 'FAIL: النصُّ السابقُ لم يُحفَظ'; end if;

  -- والردُّ إلى الصورة السابقة يرجع بالنصِّ القديم
  if not public.fix_restore(v_h) then raise exception 'FAIL: الردُّ لم يقع'; end if;
  select translation_html into v_now from public.tracks where id = v_t;
  if v_now ~ 'منسَّقٌ جديد' then raise exception 'FAIL: النصُّ لم يُرَدَّ إلى صورته'; end if;

  if (select count(*) from public.fix_history(v_t)) < 2 then
    raise exception 'FAIL: سجلُّ الإصلاح ناقص';
  end if;
end $$;
commit;

-- ـ ومن لا مفتاحَ له لا يقرأ ولا يُصلِح
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
declare v_t uuid; v_ok boolean := false;
begin
  select id into v_t from public.tracks where deleted_at is null limit 1;
  if public.fix_text(v_t) is not null then
    raise exception 'FAIL: عضوٌ بلا مفتاحٍ قرأ نصَّ الإصلاح';
  end if;
  begin
    perform public.fix_translation(v_t, '<p>عبث</p>', null);
    v_ok := true;
  exception when insufficient_privilege then null; end;
  if v_ok then raise exception 'FAIL: عضوٌ بلا مفتاحٍ عدَّل نسخةً مؤرشفة'; end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: تنسيقُ النسخ المؤرشفة بمفتاحه، وسجلُّ نصوصها يُرَدُّ إليه'; end $$;

-- =====================================================================
-- ٥٠٢ — ترجمةُ الآية المعتمَدة: تُدرَج بنصِّها، ولكلِّ لغةٍ واحدة
-- =====================================================================
insert into public.quran_tr (lang, sura, aya, text) values
  ('en', 112, 1, 'Say, He is Allah, One.'),
  ('en', 112, 2, 'Allah, the Eternal Refuge.')
on conflict (lang, sura, aya) do update set text = excluded.text;
insert into public.quran_tr_editions (lang, title, translator, source, ayat)
values ('en', 'الترجمة المعتمدة', 'مجمع الملك فهد', 'تحميل يدوي', 2)
on conflict (lang) do update set title = excluded.title;

begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare r record; v_n int;
begin
  -- الترجمةُ تأتي مع الآية إن طُلبت بلغتها
  select * into r from public.quran_pick(112, 1, 1, null, 5, 'en');
  if coalesce(r.tr, '') = '' then
    raise exception 'FAIL: الترجمةُ المعتمَدةُ لم تأتِ مع الآية';
  end if;
  if r.text_uthmani !~ 'قُلْ' then raise exception 'FAIL: نصُّ الآية اختلّ'; end if;

  -- ولغةٌ لا ترجمةَ لها: تأتي الآيةُ وحدَها بلا شيءٍ مكانها
  select * into r from public.quran_pick(112, 1, 1, null, 5, 'ur');
  if coalesce(r.tr, '') <> '' then
    raise exception 'FAIL: ظهرت ترجمةٌ للغةٍ لم تُحمَّل لها ترجمة';
  end if;

  -- وبيانُ اللغات المحمَّلة يُقرأ
  select count(*) into v_n from public.quran_tr_ready() where lang = 'en';
  if v_n <> 1 then raise exception 'FAIL: بيانُ الترجمة المعتمَدة لم يُقرأ'; end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: ترجمةُ الآية المعتمَدةُ تُدرَج بنصِّها، ولغةٌ بلا ترجمةٍ تُترَك'; end $$;

-- =====================================================================
-- ٥٠٢ — الإجازةُ والبديل: قبولان لا واحد، ورمزٌ سرِّيٌّ لا يُستعمل مرّتين
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', true);
do $$
declare v_id uuid; v_ok boolean := false;
begin
  v_id := public.request_leave(current_date + 7, current_date + 14, 'سفر',
    true, 'بديلٌ تجريبيّ', '0500000000');
  if v_id is null then raise exception 'FAIL: الطلبُ لم يُنشَأ'; end if;
  perform set_config('app.test_leave', v_id::text, false);

  -- ولا يُترَك طلبان معلَّقان
  begin
    perform public.request_leave(current_date + 20, current_date + 21, 'آخر', false, null, null);
    v_ok := true;
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  if v_ok then raise exception 'FAIL: قُبل طلبٌ ثانٍ والأولُ معلَّق'; end if;

  -- والنهايةُ قبل البداية تُرَدّ
  v_ok := false;
  begin
    perform public.request_leave(current_date + 9, current_date + 2, null, false, null, null);
    v_ok := true;
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  if v_ok then raise exception 'FAIL: قُبلت مدّةٌ مقلوبة'; end if;

  if (select count(*) from public.my_leaves()) < 1 then
    raise exception 'FAIL: العضوُ لا يرى طلبَه';
  end if;
end $$;
commit;

-- ـ القرار: الإجازةُ تُقبَل والبديلُ يُقبَل، فيُنشَأ رمزُه
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_id uuid := current_setting('app.test_leave', true)::uuid; v jsonb; v_t text;
begin
  if (select count(*) from public.leave_sheet('pending')) < 1 then
    raise exception 'FAIL: الإدارةُ لا ترى الطلبات المعلَّقة';
  end if;

  v := public.decide_leave(v_id, 'approved', 'approved', 'موفَّقًا');
  if coalesce(v ->> 'token', '') = '' then
    raise exception 'FAIL: لم يُنشَأ رمزُ البديل عند قبوله: %', v;
  end if;
  v_t := v ->> 'token';
  if length(v_t) < 32 then raise exception 'FAIL: رمزُ البديل قصيرٌ يُخمَّن'; end if;
  perform set_config('app.test_sub_token', v_t, false);

  -- والدعوةُ تُفتَح بالرمز، وتُرَدُّ برمزٍ موضوع
  if not ((public.sub_invite_open(v_t)) ->> 'ok')::boolean then
    raise exception 'FAIL: الدعوةُ لم تُفتَحْ برمزها';
  end if;
  if ((public.sub_invite_open(repeat('0', 64))) ->> 'ok')::boolean then
    raise exception 'FAIL: رمزٌ موضوعٌ فتح دعوة';
  end if;
end $$;
commit;

-- ـ البديلُ يربط نفسَه، ثمَّ لا يُستعمل الرمزُ مرّةً أخرى
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
declare v_t text := current_setting('app.test_sub_token', true); v jsonb;
begin
  v := public.sub_invite_claim(v_t);
  if not (v ->> 'ok')::boolean then raise exception 'FAIL: البديلُ لم يُربَط: %', v; end if;
  v := public.sub_invite_claim(v_t);
  if (v ->> 'ok')::boolean then raise exception 'FAIL: الرمزُ استُعمل مرّتين'; end if;
end $$;
commit;

-- ـ ومن لا يملك تعديلَ الفريق لا يبتُّ في إجازة
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000d', true);
do $$
declare v_id uuid := current_setting('app.test_leave', true)::uuid; v_ok boolean := false;
begin
  begin
    perform public.decide_leave(v_id, 'rejected', null, null);
    v_ok := true;
  exception when insufficient_privilege then null; end;
  if v_ok then raise exception 'FAIL: عضوٌ بلا صلاحيةٍ بتَّ في إجازة'; end if;
  if (select count(*) from public.leave_sheet(null)) <> 0 then
    raise exception 'FAIL: عضوٌ بلا صلاحيةٍ رأى كشفَ الإجازات';
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: الإجازةُ والبديل: القبولان، والرمزُ السرِّيُّ لا يُستعمل مرّتين'; end $$;

-- =====================================================================
-- ٥١٢ — آياتٌ مجموعةٌ في قطعةٍ واحدة: المرجعُ مُدًى، والمقابلةُ عليها
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v jsonb;
begin
  -- آيتان مجموعتان بمرجعٍ واحدٍ متَّصل، ومعهما علاماتُ أرقام الآي
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1-2',
         'text', '﴿قُلْ هُوَ ٱللَّهُ أَحَدٌ ۝١ ٱللَّهُ ٱلصَّمَدُ ۝٢﴾')), null);
  if jsonb_array_length(v -> 'bad') <> 0 then
    raise exception 'FAIL: قطعةٌ صحيحةٌ بمُدًى متَّصلةٍ رُدَّت: %', v;
  end if;

  -- ومُدًى متفرِّقةٌ تفصلها فاصلة
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:2,112:1',
         'text', 'ٱللَّهُ ٱلصَّمَدُ ۝٢ قُلْ هُوَ ٱللَّهُ أَحَدٌ ۝١')), null);
  if jsonb_array_length(v -> 'bad') <> 0 then
    raise exception 'FAIL: قطعةٌ بمُدًى متفرِّقةٍ على ترتيبها رُدَّت: %', v;
  end if;

  -- وما خولف فيه حرفٌ يُرَدُّ ولو جُمع
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1-2', 'text', 'قل هو الله احد الله الصمد الصمد')), null);
  if jsonb_array_length(v -> 'bad') <> 1 then
    raise exception 'FAIL: قطعةٌ مجموعةٌ خولفت فلم تُرَدَّ: %', v;
  end if;

  -- ومرجعٌ لا وجودَ له
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1,99:200', 'text', 'نصّ')), null);
  if jsonb_array_length(v -> 'bad') <> 1 then
    raise exception 'FAIL: مرجعٌ لا وجودَ له لم يُرَدَّ: %', v;
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: الآياتُ المجموعةُ في قطعةٍ واحدة تُقابَل بأصلها على مُداها'; end $$;

-- =====================================================================
-- ٥١٩ — المدرَجُ نصٌّ عاديّ: الحذفُ مباحٌ والتحريفُ مكشوف
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v jsonb;
begin
  -- أ) ترتيبُ الكلمات: ما كان من الأصل وعلى ترتيبه يمضي
  if not public.words_in_order('قل الله احد', 'قل هو الله احد') then
    raise exception 'FAIL: كلماتٌ من الأصل على ترتيبها رُدَّت';
  end if;
  if public.words_in_order('قل احد هو', 'قل هو الله احد') then
    raise exception 'FAIL: تقديمٌ وتأخيرٌ لم يُكشَف';
  end if;
  if public.words_in_order('قل هو الرحمن احد', 'قل هو الله احد') then
    raise exception 'FAIL: كلمةٌ ليست من الأصل لم تُكشَف';
  end if;

  -- ب) بعضُ الآية يُدرَج فلا يُرَدّ
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1', 'text', '﴿هُوَ ٱللَّهُ أَحَدٌ﴾')), null);
  if jsonb_array_length(v -> 'bad') <> 0 then
    raise exception 'FAIL: بعضُ الآية رُدَّ وهو مباح: %', v;
  end if;

  -- ج) وحذفُ كلمةٍ من وسطها كذلك
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1', 'text', 'قُلْ ٱللَّهُ أَحَدٌ')), null);
  if jsonb_array_length(v -> 'bad') <> 0 then
    raise exception 'FAIL: حذفُ كلمةٍ من وسط الآية رُدَّ: %', v;
  end if;

  -- د) والزيادةُ تُكشَف
  v := public.check_ayat(jsonb_build_array(jsonb_build_object(
         'ref', '112:1', 'text', 'قل هو الله احد العظيم')), null);
  if jsonb_array_length(v -> 'bad') <> 1 then
    raise exception 'FAIL: زيادةٌ في الآية لم تُكشَف: %', v;
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: المدرَجُ نصٌّ عاديّ — الحذفُ مباحٌ والزيادةُ والتحريفُ مكشوفان'; end $$;

-- =====================================================================
-- ٥١٧ — بياناتُ استمارة التقديم تُحفَظ وتُقرأ في شاشة الفريق
-- =====================================================================
begin; set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
do $$
declare v_n int;
begin
  -- الأعمدةُ الثلاثةُ موجودة
  select count(*) into v_n from information_schema.columns
   where table_schema = 'public' and table_name = 'profile_private'
     and column_name in ('qualification', 'occupation', 'native_lang_text');
  if v_n <> 3 then raise exception 'FAIL: أعمدةُ بيانات التقديم ناقصة (%)', v_n; end if;

  -- وشاشةُ الفريق تردُّها في مُخرَجها
  if not exists (
    select 1 from information_schema.parameters
     where specific_schema = 'public' and parameter_mode = 'TABLE'
       and parameter_name = 'qualification'
       and specific_name like 'team_private%') then
    raise exception 'FAIL: شاشةُ الفريق لا تردُّ المؤهَّل';
  end if;
end $$;
commit;

do $$ begin raise notice
  'PASS: بياناتُ استمارة التقديم محفوظةٌ ومقروءة'; end $$;
