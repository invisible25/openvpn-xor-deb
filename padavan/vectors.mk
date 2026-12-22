# Тест векторов v2.1 для платы. Подключается вторым к Makefile каталога
# src/openvpn, собранного для прошивки: компилятор, флаги и libcrypto берутся
# оттуда, а scramble2.o — тот самый, что вошёл в openvpn. Повторённые здесь флаги
# со временем разошлись бы с настоящими, и тест проверял бы не тот код.
.PHONY: ivpn-vectors
ivpn-vectors: scramble2.o
	$(CC) -I$(srcdir) $(CFLAGS) $(LDFLAGS) -o $(VEC_OUT) $(VEC_SRC) scramble2.o $(OPTIONAL_CRYPTO_LIBS)
