/*
 * Юнит-тест ядра scramble v2 (src/openvpn/scramble2.c из патча) на общих векторах
 * scramble-v2.json — тех же, что сверяет эталон на Go и тест панели на Node/OpenSSL.
 * Реализация, не проходящая векторы, несовместима, даже если работает сама с собой.
 *
 * Сборка (из корня пропатченного дерева OpenVPN):
 *   cc -O2 -Wall -Wextra -Isrc/openvpn test_scramble2.c src/openvpn/scramble2.c -lcrypto
 *   ./a.out scramble-v2.json
 *
 * JSON разбирается здесь же, минимальным парсером: в контейнере сборки нет ни
 * Node, ни библиотеки JSON, а тащить зависимость ради теста незачем.
 */
#include "scramble2.h"

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------- минимальный JSON ---------- */

enum jt { J_NULL, J_BOOL, J_NUM, J_STR, J_ARR, J_OBJ };

struct jv {
    enum jt t;
    double num;
    bool b;
    char *str;
    struct jv **items;   /* массив или значения объекта */
    char **keys;         /* ключи объекта */
    size_t n;
};

static const char *jp;

static void
jfail(const char *what)
{
    fprintf(stderr, "JSON: %s около «%.20s»\n", what, jp);
    exit(2);
}

static void
jws(void)
{
    while (isspace((unsigned char)*jp))
    {
        jp++;
    }
}

static struct jv *jparse(void);

static char *
jstring(void)
{
    if (*jp != '"')
    {
        jfail("ожидалась строка");
    }
    jp++;
    size_t cap = 64, n = 0;
    char *s = malloc(cap);
    while (*jp && *jp != '"')
    {
        char ch = *jp++;
        if (ch == '\\')
        {
            ch = *jp++;
            if (ch == 'n')
            {
                ch = '\n';
            }
            else if (ch == 'u')
            {
                /* в векторах \u не встречается вне комментария — содержимое не важно */
                jp += 4;
                ch = '?';
            }
        }
        if (n + 2 > cap)
        {
            s = realloc(s, cap *= 2);
        }
        s[n++] = ch;
    }
    if (*jp != '"')
    {
        jfail("незакрытая строка");
    }
    jp++;
    s[n] = 0;
    return s;
}

static void
jpush(struct jv *v, char *key, struct jv *item)
{
    v->items = realloc(v->items, (v->n + 1) * sizeof(*v->items));
    v->items[v->n] = item;
    if (v->t == J_OBJ)
    {
        v->keys = realloc(v->keys, (v->n + 1) * sizeof(*v->keys));
        v->keys[v->n] = key;
    }
    v->n++;
}

static struct jv *
jparse(void)
{
    struct jv *v = calloc(1, sizeof(*v));
    jws();
    if (*jp == '{' || *jp == '[')
    {
        char close = *jp == '{' ? '}' : ']';
        v->t = *jp == '{' ? J_OBJ : J_ARR;
        jp++;
        jws();
        while (*jp != close)
        {
            char *key = NULL;
            if (v->t == J_OBJ)
            {
                key = jstring();
                jws();
                if (*jp++ != ':')
                {
                    jfail("ожидалось ':'");
                }
            }
            jpush(v, key, jparse());
            jws();
            if (*jp == ',')
            {
                jp++;
                jws();
            }
            else if (*jp != close)
            {
                jfail("ожидалось ',' или конец");
            }
        }
        jp++;
    }
    else if (*jp == '"')
    {
        v->t = J_STR;
        v->str = jstring();
    }
    else if (!strncmp(jp, "true", 4) || !strncmp(jp, "false", 5))
    {
        v->t = J_BOOL;
        v->b = *jp == 't';
        jp += v->b ? 4 : 5;
    }
    else if (!strncmp(jp, "null", 4))
    {
        jp += 4;
    }
    else
    {
        char *end;
        v->t = J_NUM;
        v->num = strtod(jp, &end);
        if (end == jp)
        {
            jfail("неизвестное значение");
        }
        jp = end;
    }
    return v;
}

static struct jv *
jget(const struct jv *o, const char *key)
{
    for (size_t i = 0; o && o->t == J_OBJ && i < o->n; i++)
    {
        if (!strcmp(o->keys[i], key))
        {
            return o->items[i];
        }
    }
    return NULL;
}

static const char *
jstr(const struct jv *o, const char *key)
{
    struct jv *v = jget(o, key);
    return v && v->t == J_STR ? v->str : "";
}

static bool
jbool(const struct jv *o, const char *key)
{
    struct jv *v = jget(o, key);
    return v && v->t == J_BOOL && v->b;
}

static int64_t
jnum(const struct jv *o, const char *key)
{
    struct jv *v = jget(o, key);
    return v && v->t == J_NUM ? (int64_t)v->num : 0;
}

/* ---------- помощники ---------- */

static int failures, checks;

static void
check(bool ok, const char *fmt, ...)
{
    checks++;
    if (!ok)
    {
        va_list ap;
        failures++;
        fprintf(stderr, "FAIL: ");
        va_start(ap, fmt);
        vfprintf(stderr, fmt, ap);
        va_end(ap);
        fprintf(stderr, "\n");
    }
}

/* hex → новый буфер; *len — длина. */
static uint8_t *
unhex(const char *h, size_t *len)
{
    size_t n = strlen(h) / 2;
    uint8_t *b = malloc(n + 1);
    for (size_t i = 0; i < n; i++)
    {
        unsigned v;
        sscanf(h + 2 * i, "%2x", &v);
        b[i] = (uint8_t)v;
    }
    *len = n;
    return b;
}

static bool
eqhex(const uint8_t *b, size_t len, const char *h)
{
    size_t n;
    uint8_t *w = unhex(h, &n);
    bool ok = n == len && memcmp(w, b, n) == 0;
    free(w);
    return ok;
}

/* ---------- тесты ---------- */

static void
test_key(const struct jv *root, struct s2_codec **codec)
{
    uint8_t key[S2_KEY_LEN];
    const char *text = jstr(root, "key");
    check(s2_parse_key(text, key) == 0, "ключ векторов не разобран");
    *codec = s2_codec_new(key);
    check(*codec != NULL, "s2_codec_new");

    uint8_t udp[32], c2s[32], s2c[32];
    s2_codec_subkeys(*codec, udp, c2s, s2c);
    const struct jv *sk = jget(root, "subkeys");
    check(eqhex(udp, 32, jstr(sk, "udp")), "подключ udp");
    check(eqhex(c2s, 32, jstr(sk, "c2s")), "подключ c2s");
    check(eqhex(s2c, 32, jstr(sk, "s2c")), "подключ s2c");

    /* Неканоническая запись, длина, '=' и чужой алфавит — отказ. */
    char bad[64];
    snprintf(bad, sizeof(bad), "%s", text);
    bad[42] = bad[42] == '0' ? '1' : '0' + 1; /* ненулевые младшие биты */
    check(s2_parse_key(bad, key) != 0, "неканонический ключ принят: %s", bad);
    snprintf(bad, sizeof(bad), "%.42s", text);
    check(s2_parse_key(bad, key) != 0, "ключ из 42 символов принят");
    snprintf(bad, sizeof(bad), "%.42s=", text);
    check(s2_parse_key(bad, key) != 0, "ключ с '=' принят");
    snprintf(bad, sizeof(bad), "+%.42s", text + 1);
    check(s2_parse_key(bad, key) != 0, "ключ с '+' принят");
}

static void
test_udp(const struct jv *root, struct s2_codec *c)
{
    const struct jv *arr = jget(root, "udp");
    check(arr && arr->n > 0, "нет векторов udp");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        size_t nl, pl, padl, dl;
        uint8_t *nonce = unhex(jstr(v, "nonce"), &nl);
        uint8_t *payload = unhex(jstr(v, "payload"), &pl);
        uint8_t *pad = unhex(jstr(v, "pad"), &padl);
        uint8_t *want = unhex(jstr(v, "datagram"), &dl);
        bool auth = jbool(v, "auth");
        uint32_t ts = (uint32_t)jnum(v, "ts");

        uint8_t out[4096];
        int n = s2_udp_seal(c, nonce, payload, pl, auth, ts, pad, padl, out, sizeof(out));
        check(n >= 0 && (size_t)n == dl && !memcmp(out, want, dl), "udp %s: сборка", name);

        /* Разбор — без политики сервера и без кэша (см. раздел 7 спецификации). */
        size_t off = 0, plen = 0;
        int r = s2_udp_open(c, want, dl, ts ? ts : 1765630000, NULL, false, &off, &plen);
        check(r == S2_OK && plen == pl && !memcmp(want + off, payload, pl),
              "udp %s: разбор (%s)", name, s2_strerror(r));
        free(nonce);
        free(payload);
        free(pad);
        free(want);
    }
}

static void
test_udp_reject(const struct jv *root, struct s2_codec *c)
{
    const struct jv *arr = jget(root, "udpReject");
    check(arr && arr->n > 0, "нет векторов udpReject");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        size_t dl, off, plen;
        uint8_t *d = unhex(jstr(v, "datagram"), &dl);
        uint8_t *work = malloc(dl + 1);
        int64_t now = jnum(v, "now");
        bool req = jbool(v, "requireAuth");
        struct s2_replay *rc = s2_replay_new(1024);
        if (jbool(v, "openTwice"))
        {
            memcpy(work, d, dl);
            int r0 = s2_udp_open(c, work, dl, now, rc, req, &off, &plen);
            check(r0 == S2_OK, "udpReject %s: первый разбор (%s)", name, s2_strerror(r0));
        }
        memcpy(work, d, dl);
        int r = s2_udp_open(c, work, dl, now, rc, req, &off, &plen);
        check(r != S2_OK && !strcmp(s2_strerror(r), jstr(v, "error")),
              "udpReject %s: ждали %s, получили %s", name, jstr(v, "error"), s2_strerror(r));
        s2_replay_free(rc);
        free(work);
        free(d);
    }
}

/* Подать данные в s2_tcp_in кусками по step байт, собрать выход. */
static size_t
feed(struct s2_tcp *t, const uint8_t *in, size_t len, size_t step, int64_t now,
     uint8_t *out, int *err)
{
    size_t got = 0;
    *err = 0;
    for (size_t i = 0; i < len; i += step)
    {
        size_t k = len - i < step ? len - i : step;
        uint8_t chunk[4096];
        memcpy(chunk, in + i, k);
        int r = s2_tcp_in(t, chunk, k, now);
        if (r < 0)
        {
            *err = -r;
            return got;
        }
        memcpy(out + got, chunk, (size_t)r);
        got += (size_t)r;
    }
    return got;
}

static void
test_tcp(const struct jv *root, struct s2_codec *c)
{
    const struct jv *arr = jget(root, "tcp");
    check(arr && arr->n > 0, "нет векторов tcp");
    static const size_t steps[] = { 1, 7, 34, 4096 };
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        size_t nl, jl, pl, cpl, cml, sjl, spl, sml;
        uint8_t *nonce = unhex(jstr(v, "nonce"), &nl);
        uint8_t *junk = unhex(jstr(v, "junk"), &jl);
        uint8_t *pre = unhex(jstr(v, "preamble"), &pl);
        uint8_t *c2s_plain = unhex(jstr(v, "c2sPlain"), &cpl);
        uint8_t *c2s_masked = unhex(jstr(v, "c2sMasked"), &cml);
        uint8_t *sjunk = unhex(jstr(v, "serverJunk"), &sjl);
        uint8_t *s2c_plain = unhex(jstr(v, "s2cPlain"), &spl);
        uint8_t *s2c_masked = unhex(jstr(v, "s2cMasked"), &sml);
        uint32_t ts = (uint32_t)jnum(v, "ts");

        /* Клиент: преамбула и маска потока. */
        struct s2_tcp *cl = s2_tcp_new(c, false, NULL);
        s2_tcp_set_test_prefix(cl, nonce, ts, junk, jl);
        uint8_t buf[8192];
        int n = s2_tcp_out_prefix(cl, buf, sizeof(buf), ts);
        check(n >= 0 && (size_t)n == pl && !memcmp(buf, pre, pl), "tcp %s: преамбула", name);
        check(s2_tcp_out_prefix(cl, buf, sizeof(buf), ts) == 0, "tcp %s: префикс дважды", name);
        memcpy(buf, c2s_plain, cpl);
        /* маска по кускам — дробление записи на неё не влияет */
        s2_tcp_mask_out(cl, buf, 3);
        s2_tcp_mask_out(cl, buf + 3, cpl - 3);
        check(!memcmp(buf, c2s_masked, cml), "tcp %s: поток клиента", name);

        for (size_t s = 0; s < sizeof(steps) / sizeof(steps[0]); s++)
        {
            /* Сервер: преамбула + поток клиента, порезанные на сегменты. */
            uint8_t in[8192], out[8192];
            memcpy(in, pre, pl);
            memcpy(in + pl, c2s_masked, cml);
            struct s2_replay *rc = s2_replay_new(64);
            struct s2_tcp *sv = s2_tcp_new(c, true, rc);
            int err;
            size_t got = feed(sv, in, pl + cml, steps[s], ts, out, &err);
            check(!err && got == cpl && !memcmp(out, c2s_plain, cpl),
                  "tcp %s: сервер, сегменты по %zu (%s)", name, steps[s], s2_strerror(err));

            /* Ответ сервера: префикс junk и поток под K_s2c. */
            s2_tcp_set_test_prefix(sv, NULL, 0, sjunk, sjl);
            uint8_t resp[8192];
            int pn = s2_tcp_out_prefix(sv, resp, sizeof(resp), ts);
            check(pn == (int)(2 + sjl), "tcp %s: префикс сервера", name);
            memcpy(resp + pn, s2c_plain, spl);
            s2_tcp_mask_out(sv, resp + pn, spl);
            check((size_t)pn + spl == sml && !memcmp(resp, s2c_masked, sml),
                  "tcp %s: поток сервера", name);

            /* Клиент снимает маску и пропускает junk, тоже по сегментам. */
            struct s2_tcp *cl2 = s2_tcp_new(c, false, NULL);
            s2_tcp_set_test_prefix(cl2, nonce, ts, junk, jl);
            s2_tcp_out_prefix(cl2, buf, sizeof(buf), ts);
            got = feed(cl2, s2c_masked, sml, steps[s], ts, out, &err);
            check(!err && got == spl && !memcmp(out, s2c_plain, spl),
                  "tcp %s: клиент, сегменты по %zu (%s)", name, steps[s], s2_strerror(err));

            /* Та же преамбула повторно на том же процессе — повтор. */
            struct s2_tcp *sv2 = s2_tcp_new(c, true, rc);
            feed(sv2, pre, pl, 4096, ts, out, &err);
            check(err == S2_ERR_REPLAY, "tcp %s: повтор преамбулы (%s)", name, s2_strerror(err));
            check(s2_tcp_failed(sv2), "tcp %s: повтор не перевёл в отказ", name);
            int64_t dl = s2_tcp_fail_deadline(sv2) - ts;
            check(dl >= 5 && dl <= 60, "tcp %s: срок молчания %lld вне 5..60", name, (long long)dl);
            /* После отказа всё отбрасывается. */
            uint8_t more[8] = { 0 };
            check(s2_tcp_in(sv2, more, sizeof(more), ts) < 0, "tcp %s: данные после отказа", name);

            s2_tcp_free(sv);
            s2_tcp_free(sv2);
            s2_tcp_free(cl2);
            s2_replay_free(rc);
        }
        s2_tcp_free(cl);
        free(nonce);
        free(junk);
        free(pre);
        free(c2s_plain);
        free(c2s_masked);
        free(sjunk);
        free(s2c_plain);
        free(s2c_masked);
    }
}

static void
test_tcp_reject(const struct jv *root, struct s2_codec *c)
{
    const struct jv *arr = jget(root, "tcpReject");
    check(arr && arr->n > 0, "нет векторов tcpReject");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        const char *want = jstr(v, "error");
        size_t pl, used = 0, need = 0;
        uint8_t nonce[S2_NONCE_LEN];
        uint8_t *pre = unhex(jstr(v, "preamble"), &pl);
        int64_t now = jnum(v, "now");
        struct s2_replay *rc = s2_replay_new(64);
        int r = s2_tcp_parse_preamble(c, pre, pl, now, rc, &used, &need, nonce);
        check(r != S2_OK && !strcmp(s2_strerror(r), want),
              "tcpReject %s: ждали %s, получили %s", name, want, s2_strerror(r));

        /* Через автомат соединения: «need more» — ждать, не отказ. */
        struct s2_tcp *sv = s2_tcp_new(c, true, rc);
        uint8_t *w = malloc(pl + 1);
        memcpy(w, pre, pl);
        int t = s2_tcp_in(sv, w, pl, now);
        if (!strcmp(want, "need more"))
        {
            check(t == 0 && !s2_tcp_failed(sv), "tcpReject %s: автомат не ждёт", name);
        }
        else
        {
            check(t < 0 && !strcmp(s2_strerror(t), want) && s2_tcp_failed(sv),
                  "tcpReject %s: автомат (%s)", name, s2_strerror(t));
        }
        free(w);
        s2_tcp_free(sv);
        s2_replay_free(rc);
        free(pre);
    }
}

/* Политика отправки: A по опкоду, хвост у коротких, сервер требует A. */
static void
test_policy(struct s2_codec *c)
{
    const int64_t now = 1765630000;
    uint8_t payload[1400], out[2048];
    memset(payload, 0x5a, sizeof(payload));

    for (int op = 0; op < 32; op++)
    {
        payload[0] = (uint8_t)(op << 3);
        for (int k = 0; k < 8; k++)
        {
            size_t len = k % 2 ? 1400 : 40;
            int n = s2_udp_seal_auto(c, payload, len, now, out, sizeof(out));
            bool auth = op == 7 || op == 10;
            size_t base = len + (auth ? S2_OVERHEAD_UDP_AUTH : S2_OVERHEAD_UDP);
            size_t maxpad = (auth || len < 128) ? S2_MAX_PAD : 0;
            check(n >= (int)base && n <= (int)(base + maxpad), "политика: op %d len %zu размер %d",
                  op, len, n);
            struct s2_replay *rc = s2_replay_new(16);
            size_t off, plen;
            int r = s2_udp_open(c, out, (size_t)n, now, rc, true, &off, &plen);
            check(r == S2_OK && plen == len && !memcmp(out + off, payload, len),
                  "политика: op %d разбор (%s)", op, s2_strerror(r));
            s2_replay_free(rc);
        }
    }

    /* Хвост не влезает в буфер — пакет уходит без него, а не теряется. */
    payload[0] = 7 << 3;
    int n = s2_udp_seal_auto(c, payload, 100, now, out, 100 + S2_OVERHEAD_UDP_AUTH);
    check(n == 100 + S2_OVERHEAD_UDP_AUTH, "политика: без места под хвост (%d)", n);
    check(s2_udp_seal_auto(c, payload, 100, now, out, 100) < 0, "политика: мало места — ошибка");
}

static void
test_replay_full(void)
{
    struct s2_replay *rc = s2_replay_new(4);
    uint8_t n[S2_NONCE_LEN] = { 0 };
    const int64_t now = 1000;
    for (int i = 0; i < 4; i++)
    {
        n[0] = (uint8_t)i;
        check(s2_replay_add(rc, n, now), "кэш: запись %d", i);
    }
    n[0] = 4;
    check(!s2_replay_add(rc, n, now), "кэш полон, а запись принята");
    n[0] = 1;
    check(!s2_replay_add(rc, n, now + 239), "повтор внутри окна принят");
    /* Через 2 × 120 с записи истекают, и место освобождается. */
    n[0] = 4;
    check(s2_replay_add(rc, n, now + 240), "кэш не освободился после окна");
    n[0] = 1;
    check(s2_replay_add(rc, n, now + 240), "истёкший nonce не принят заново");
    s2_replay_free(rc);

    /* Много записей: таблица не деградирует и не теряет повторы. */
    rc = s2_replay_new(50000);
    for (uint32_t i = 0; i < 50000; i++)
    {
        memcpy(n, &i, sizeof(i));
        check(s2_replay_add(rc, n, now), "кэш 50000: запись %u", i);
    }
    for (uint32_t i = 0; i < 50000; i += 997)
    {
        memcpy(n, &i, sizeof(i));
        check(!s2_replay_add(rc, n, now + 1), "кэш 50000: повтор %u принят", i);
    }
    s2_replay_free(rc);
}

int
main(int argc, char **argv)
{
    if (argc != 2)
    {
        fprintf(stderr, "использование: %s scramble-v2.json\n", argv[0]);
        return 2;
    }
    FILE *f = fopen(argv[1], "rb");
    if (!f)
    {
        perror(argv[1]);
        return 2;
    }
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *text = malloc((size_t)sz + 1);
    if (fread(text, 1, (size_t)sz, f) != (size_t)sz)
    {
        perror("fread");
        return 2;
    }
    text[sz] = 0;
    fclose(f);
    jp = text;
    struct jv *root = jparse();

    struct s2_codec *c = NULL;
    test_key(root, &c);
    if (c)
    {
        test_udp(root, c);
        test_udp_reject(root, c);
        test_tcp(root, c);
        test_tcp_reject(root, c);
        test_policy(c);
    }
    test_replay_full();
    s2_codec_free(c);

    printf("scramble v2: проверок %d, ошибок %d\n", checks, failures);
    return failures ? 1 : 0;
}
