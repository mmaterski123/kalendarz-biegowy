# Kalendarz biegowy: uruchomienie

1. **Supabase**: załóż projekt, w SQL Editor uruchom `schema.sql`.
2. **Facebook**: na developers.facebook.com utwórz apkę (typ Consumer / Facebook Login). W Supabase → Authentication → Providers → Facebook wklej App ID i App Secret, a z Supabase skopiuj Callback URL do ustawień Facebook Login → Valid OAuth Redirect URIs.
3. **Supabase → Authentication → URL Configuration**: ustaw Site URL na adres GitHub Pages (np. `https://twojnick.github.io/kalendarz-biegowy/`).
4. W `index.html` uzupełnij `SUPABASE_URL` i `SUPABASE_ANON_KEY` (klucz anon jest publiczny, dostępu pilnuje RLS).
5. Wrzuć `index.html` do repo i włącz GitHub Pages (Settings → Pages).
6. Zaloguj się jako pierwszy przez FB, potem w SQL Editor nadaj sobie uprawnienia:
   ```sql
   update allowed_users set approved = true, is_admin = true where name = 'Twoje Imię Nazwisko';
   ```
   Znajomych zatwierdzasz już przyciskiem w aplikacji.
7. Żeby znajomi mogli się logować, przełącz apkę FB w tryb Live (wymaga polityki prywatności i ikony apki).
