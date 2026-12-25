// From Supabase > Project Settings > API Keys. The publishable key is meant to be public.
// On your own computer (localhost) the app uses the practice server instead (npm run dev).
window.HUB_CONFIG = /^(localhost|127\.0\.0\.1)$/.test(location.hostname) ? { url: '', key: '' } : {
  url: 'https://hhabexhivaeipxtmmbpb.supabase.co',
  key: 'sb_publishable_4cUzhgyUI5kHsBF0HM7AWg_wc070Zum'
};
