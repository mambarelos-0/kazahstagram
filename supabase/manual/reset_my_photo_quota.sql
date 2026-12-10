-- РАЗОВЫЙ СБРОС. Сначала примените bundle 20270109. Выполняйте в SQL Editor.
-- Замените UUID ниже на свой User UID из Supabase -> Authentication -> Users.
-- Не присылайте ключи и пароли. Новые generating-задачи не сбрасываются.
-- Зависшие более 15 минут запросы считаются неопределёнными и могли быть платными.
-- Неопределённые прошлые запросы могли быть оплачены Yandex.
do $$
declare target_user uuid := null; -- ВМЕСТО null УКАЖИТЕ 'ваш-user-uid'::uuid
        reset_count integer; attempts_count integer;
begin
 if target_user is null or not exists(select 1 from auth.users where id=target_user) then
  raise exception 'Укажите настоящий User UID в target_user.';
 end if;
 update public.kazahstagram_post_images set state='failed',updated_at=now()
  where actor_id=target_user and state='generating' and updated_at<now()-interval '15 minutes';
 update public.kazahstagram_post_images set quota_counted=false
  where actor_id=target_user and created_at>now()-interval '24 hours' and state<>'generating' and quota_counted;
 get diagnostics reset_count=row_count;
 delete from public.kazahstagram_image_attempts where actor_id=target_user;
 get diagnostics attempts_count=row_count;
 raise notice 'Сброшено записей: %, попыток: %. Недавние активные задачи не изменены.',reset_count,attempts_count;
end $$;
