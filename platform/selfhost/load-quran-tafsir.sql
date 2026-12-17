-- تحميلُ التفسير الميسَّر آيةً آيةً (ملاحظة ٥١٨)
--   يُنتظَر ملفٌّ كلُّ سطرٍ فيه: سورة|آية|النص — كصيغة نصِّ المصحف
--   ويُستدعى بمتغيِّراته:
--     psql -v title='التفسير الميسَّر' -v source='...' -f هذا الملف
\set ON_ERROR_STOP on
begin;

create temp table tf_raw (line text);
\copy tf_raw from '/tmp/tafsir.txt' with (format text)

-- التفسيرُ واحدٌ معتمَد: ما كان قبلُ يُرفَع ويحلُّ الجديدُ محلَّه
delete from public.quran_tafsir;

insert into public.quran_tafsir (sura, aya, text)
select (m[1])::int, (m[2])::int, btrim(m[3])
  from (select regexp_match(line, '^([0-9]{1,3})\|([0-9]{1,3})\|(.+)$') m
          from tf_raw) s
 where m is not null
on conflict (sura, aya) do update set text = excluded.text;

insert into public.quran_tafsir_edition (id, title, source)
values (true, :'title', nullif(:'source', ''))
on conflict (id) do update
  set title = excluded.title, source = excluded.source;

select public.quran_tafsir_count();

commit;

select title, source, ayat from public.quran_tafsir_edition;
