-- Photo and video storage. Run after schema.sql.
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types) values
 ('photos','photos',true,1048576,array['image/jpeg']),
 ('videos','videos',true,83886080,array['video/mp4','video/quicktime','video/webm']) on conflict (id) do nothing;
create policy "hub upload photos" on storage.objects for insert to authenticated with check (bucket_id='photos' and (storage.foldername(name))[1]=auth.uid()::text and public.hub_can_upload());
create policy "hub upload videos" on storage.objects for insert to authenticated with check (bucket_id='videos' and (storage.foldername(name))[1]=auth.uid()::text and public.hub_can_upload() and public.hub_videos_on());
create policy "hub see own files" on storage.objects for select to authenticated using (bucket_id in ('photos','videos') and (storage.foldername(name))[1]=auth.uid()::text);
create policy "hub delete own files" on storage.objects for delete to authenticated using (bucket_id in ('photos','videos') and (storage.foldername(name))[1]=auth.uid()::text);
create policy "hub admins see files" on storage.objects for select to authenticated using (bucket_id in ('photos','videos') and public.hub_is_admin());
create policy "hub admins delete files" on storage.objects for delete to authenticated using (bucket_id in ('photos','videos') and public.hub_is_admin());
