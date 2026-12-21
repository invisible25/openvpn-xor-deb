## Что и зачем

<!-- Что меняется и почему. Без ключей scramble, <tls-crypt> и адресов серверов. -->

## Проверка

- [ ] `build.yml` зелёный: все системы, loopback
- [ ] менялись `build/patches/2.6.24` или `build/scramble2` — прогнаны `windows.yml`, `android.yml`, `mac.yml`
- [ ] менялся `scramble2.c`/`scramble2.h` — та же правка в `android/patches/50-scramble-v2.1-openvpn28.diff`, счётчики хунков поправлены
- [ ] изменён `build/scramble2/scramble-v2.1.json` — та же правка в векторах панели
- [ ] `sources.lock`: суммы и подписи — через `update-sources.sh`, не руками
- [ ] УСТАНОВКА.md соответствует изменению
- [ ] выпуск — запись в CHANGELOG.md
- [ ] в логах, описании и тестовых профилях нет ключей `scramble` и адресов серверов
