/*
 * Юнит-тест ядра scramble v2.1 (src/openvpn/scramble2.c из патча) на общих векторах
 * scramble-v2.1.json — тех же, что сверяет эталон на Go и тест панели на Node/OpenSSL.
 * Реализация, не проходящая векторы, несовместима, даже если работает сама с собой.
 *
 * Сборка (из корня пропатченного дерева OpenVPN):
 *   cc -O2 -Wall -Wextra -Isrc/openvpn test_scramble2.c src/openvpn/scramble2.c -lcrypto
 *   ./a.out scramble-v2.1.json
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

struct pair {
    struct s2_codec *cl, *sv;
};

static void
test_key(const struct jv *root, struct pair *p)
{
    uint8_t key[S2_KEY_LEN];
    const char *text = jstr(jget(root, "instances"), "0");
    check(s2_parse_key(text, key) == 0, "ключ векторов не разобран");
    p->cl = s2_codec_new(key, false);
    p->sv = s2_codec_new(key, true);
    check(p->cl && p->sv, "s2_codec_new");

    uint8_t utx[32], urx[32], ttx[32], trx[32];
    int close_after = 0;
    const struct jv *sk = jget(root, "subkeys");
    s2_codec_subkeys(p->cl, utx, urx, ttx, trx, &close_after);
    check(eqhex(utx, 32, jstr(sk, "udpC2S")), "подключ udp c2s");
    check(eqhex(urx, 32, jstr(sk, "udpS2C")), "подключ udp s2c");
    check(eqhex(ttx, 32, jstr(sk, "tcpC2S")), "подключ tcp c2s");
    check(eqhex(trx, 32, jstr(sk, "tcpS2C")), "подключ tcp s2c");
    check(close_after == jnum(root, "closeAfter"), "срок закрытия %d", close_after);
    s2_codec_subkeys(p->sv, utx, urx, ttx, trx, &close_after);
    check(eqhex(urx, 32, jstr(sk, "udpC2S")) && eqhex(utx, 32, jstr(sk, "udpS2C"))
          && eqhex(trx, 32, jstr(sk, "tcpC2S")) && eqhex(ttx, 32, jstr(sk, "tcpS2C")),
          "направления ключей у сервера");

    /* Неканоническая запись, длина, '=' и чужой алфавит — отказ. */
    char bad[64];
    snprintf(bad, sizeof(bad), "%s", text);
    bad[42] = (char)(bad[42] + 1); /* ненулевые младшие биты */
    check(s2_parse_key(bad, key) != 0, "неканонический ключ принят: %s", bad);
    snprintf(bad, sizeof(bad), "%.42s", text);
    check(s2_parse_key(bad, key) != 0, "ключ из 42 символов принят");
    snprintf(bad, sizeof(bad), "%.42s=", text);
    check(s2_parse_key(bad, key) != 0, "ключ с '=' принят");
    snprintf(bad, sizeof(bad), "+%.42s", text + 1);
    check(s2_parse_key(bad, key) != 0, "ключ с '+' принят");
}

static void
set_policy(struct s2_codec *c, const char *hex)
{
    size_t n;
    struct s2_policy p;
    uint8_t *b = unhex(hex, &n);
    check(n == S2_POLICY_LEN && s2_policy_unpack(b, &p), "политика вектора вне границ");
    s2_codec_set_policy(c, &p);
    free(b);
}

static void
test_policy_vectors(const struct jv *root)
{
    const struct jv *arr = jget(root, "policy");
    check(arr && arr->n > 0, "нет векторов policy");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        size_t n;
        struct s2_policy p;
        uint8_t back[S2_POLICY_LEN];
        uint8_t *b = unhex(jstr(arr->items[i], "bytes"), &n);
        const char *name = jstr(arr->items[i], "name");
        check(n == S2_POLICY_LEN && s2_policy_unpack(b, &p) == jbool(arr->items[i], "valid"),
              "политика %s: границы", name);
        s2_policy_pack(&p, back);
        check(!memcmp(b, back, S2_POLICY_LEN), "политика %s: упаковка", name);
        free(b);
    }
}

static void
test_udp(const struct jv *root, const struct pair *p)
{
    const struct jv *arr = jget(root, "udp");
    check(arr && arr->n > 0, "нет векторов udp");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        const bool c2s = !strcmp(jstr(v, "dir"), "c2s");
        struct s2_codec *tx = c2s ? p->cl : p->sv, *rx = c2s ? p->sv : p->cl;
        size_t nl, pl, padl, dl;
        uint8_t *nonce = unhex(jstr(v, "nonce"), &nl);
        uint8_t *payload = unhex(jstr(v, "payload"), &pl);
        uint8_t *pad = unhex(jstr(v, "pad"), &padl);
        uint8_t *want = unhex(jstr(v, "datagram"), &dl);
        const bool auth = jbool(v, "auth");
        const uint32_t ts = (uint32_t)jnum(v, "ts");
        const bool policy = jstr(v, "policy")[0] != 0;

        check(s2_is_start(payload, pl, c2s) == auth, "udp %s: тег по опкоду", name);
        if (policy)
        {
            set_policy(tx, jstr(v, "policy"));
            s2_codec_set_policy(rx, &s2_policy_default);
        }
        uint8_t out[4096];
        int n = s2_udp_seal(tx, nonce, payload, pl, auth, ts, pad, padl, out, sizeof(out));
        check(n >= 0 && (size_t)n == dl && !memcmp(out, want, dl), "udp %s: сборка", name);

        size_t off = 0, plen = 0;
        int r = s2_udp_open(rx, want, dl, ts ? ts : 1765630000, NULL, &off, &plen);
        check(r == S2_OK && plen == pl && !memcmp(want + off, payload, pl),
              "udp %s: разбор (%s)", name, s2_strerror(r));
        if (policy)
        {
            uint8_t got[S2_POLICY_LEN];
            s2_policy_pack(s2_codec_policy(rx), got);
            check(eqhex(got, S2_POLICY_LEN, jstr(v, "policy")), "udp %s: политика", name);
        }
        free(nonce);
        free(payload);
        free(pad);
        free(want);
    }
}

static void
test_udp_reject(const struct jv *root, const struct pair *p)
{
    const struct jv *arr = jget(root, "udpReject");
    check(arr && arr->n > 0, "нет векторов udpReject");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        struct s2_codec *rx = !strcmp(jstr(v, "dir"), "c2s") ? p->sv : p->cl;
        size_t dl, off, plen;
        uint8_t *d = unhex(jstr(v, "datagram"), &dl);
        uint8_t *work = malloc(dl + 1);
        int64_t now = jnum(v, "now");
        struct s2_replay *rc = s2_replay_new(1024, jnum(v, "started"));
        if (jbool(v, "openTwice"))
        {
            memcpy(work, d, dl);
            int r0 = s2_udp_open(rx, work, dl, now, rc, &off, &plen);
            check(r0 == S2_OK, "udpReject %s: первый разбор (%s)", name, s2_strerror(r0));
        }
        memcpy(work, d, dl);
        int r = s2_udp_open(rx, work, dl, now, rc, &off, &plen);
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

/* Преамбула и поток одной стороны против вектора. */
static void
tcp_send_check(struct s2_tcp *t, const char *name, const uint8_t *pre, size_t pl,
               const uint8_t *plain, size_t len, const uint8_t *masked, int64_t now)
{
    uint8_t buf[8192];
    int n = s2_tcp_out_prefix(t, buf, sizeof(buf), now);
    check(n >= 0 && (size_t)n == pl && !memcmp(buf, pre, pl), "tcp %s: преамбула", name);
    check(s2_tcp_out_prefix(t, buf, sizeof(buf), now) == 0, "tcp %s: преамбула дважды", name);
    memcpy(buf, plain, len);
    /* маска по кускам — дробление на неё не влияет */
    s2_tcp_mask_out(t, buf, 3);
    s2_tcp_mask_out(t, buf + 3, len - 3);
    check(!memcmp(buf, masked, len), "tcp %s: поток", name);
}

static void
test_tcp(const struct jv *root, const struct pair *p)
{
    const struct jv *arr = jget(root, "tcp");
    check(arr && arr->n > 0, "нет векторов tcp");
    static const size_t steps[] = { 1, 7, 34, 4096 };
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        size_t nl, cjl, cpl, crl, cml, ckl, sjl, spl, srl, sml, skl;
        uint8_t *nonce = unhex(jstr(v, "nonce"), &nl);
        uint8_t *cjunk = unhex(jstr(v, "clientJunk"), &cjl);
        uint8_t *cpre = unhex(jstr(v, "clientPreamble"), &cpl);
        uint8_t *crec = unhex(jstr(v, "c2sPlain"), &crl);
        uint8_t *cmask = unhex(jstr(v, "c2sMasked"), &cml);
        uint8_t *cpkt = unhex(jstr(v, "c2sPackets"), &ckl);
        uint8_t *sjunk = unhex(jstr(v, "serverJunk"), &sjl);
        uint8_t *spre = unhex(jstr(v, "serverPreamble"), &spl);
        uint8_t *srec = unhex(jstr(v, "s2cPlain"), &srl);
        uint8_t *smask = unhex(jstr(v, "s2cMasked"), &sml);
        uint8_t *spkt = unhex(jstr(v, "s2cPackets"), &skl);
        const uint32_t ts = (uint32_t)jnum(v, "ts");
        set_policy(p->sv, jstr(v, "policy"));

        for (size_t s = 0; s < sizeof(steps) / sizeof(steps[0]); s++)
        {
            uint8_t in[8192], out[8192];
            int err;
            struct s2_replay *rc = s2_replay_new(64, ts);
            struct s2_tcp *cl = s2_tcp_new(p->cl, NULL, ts);
            struct s2_tcp *sv = s2_tcp_new(p->sv, rc, ts);

            s2_tcp_set_test_prefix(cl, nonce, ts, cjunk, cjl);
            tcp_send_check(cl, name, cpre, cpl, crec, crl, cmask, ts);

            /* Сервер молчит, пока не получил преамбулу. */
            check(s2_tcp_out_prefix(sv, out, sizeof(out), ts) < 0,
                  "tcp %s: сервер заговорил первым", name);
            memcpy(in, cpre, cpl);
            memcpy(in + cpl, cmask, cml);
            size_t got = feed(sv, in, cpl + cml, steps[s], ts, out, &err);
            check(!err && got == ckl && !memcmp(out, cpkt, ckl),
                  "tcp %s: приём сервера, по %zu (%s)", name, steps[s], s2_strerror(err));
            check(s2_tcp_established(sv) && s2_tcp_deadline(sv) == 0,
                  "tcp %s: срок закрытия у своего", name);

            s2_tcp_set_test_prefix(sv, NULL, 0, sjunk, sjl);
            tcp_send_check(sv, name, spre, spl, srec, srl, smask, ts);

            s2_codec_set_policy(p->cl, &s2_policy_default);
            memcpy(in, spre, spl);
            memcpy(in + spl, smask, sml);
            got = feed(cl, in, spl + sml, steps[s], ts, out, &err);
            check(!err && got == skl && !memcmp(out, spkt, skl),
                  "tcp %s: приём клиента, по %zu (%s)", name, steps[s], s2_strerror(err));
            uint8_t pol[S2_POLICY_LEN];
            s2_policy_pack(s2_codec_policy(p->cl), pol);
            check(eqhex(pol, S2_POLICY_LEN, jstr(v, "policy")), "tcp %s: политика", name);

            /* Та же преамбула повторно на том же процессе — повтор и молчание. */
            struct s2_tcp *sv2 = s2_tcp_new(p->sv, rc, ts);
            feed(sv2, cpre, cpl, 4096, ts, out, &err);
            check(err == S2_ERR_REPLAY, "tcp %s: повтор преамбулы (%s)", name, s2_strerror(err));
            check(s2_tcp_deadline(sv2) == ts + jnum(root, "closeAfter"),
                  "tcp %s: срок закрытия чужого", name);
            uint8_t more[8] = { 0 };
            check(s2_tcp_in(sv2, more, sizeof(more), ts) < 0, "tcp %s: данные после отказа", name);
            check(s2_tcp_out_prefix(sv2, out, sizeof(out), ts) < 0, "tcp %s: ответ чужому", name);

            s2_tcp_free(cl);
            s2_tcp_free(sv);
            s2_tcp_free(sv2);
            s2_replay_free(rc);
        }
        free(nonce);
        free(cjunk);
        free(cpre);
        free(crec);
        free(cmask);
        free(cpkt);
        free(sjunk);
        free(spre);
        free(srec);
        free(smask);
        free(spkt);
    }
}

static void
test_tcp_reject(const struct jv *root, const struct pair *p)
{
    const struct jv *arr = jget(root, "tcpReject");
    check(arr && arr->n > 0, "нет векторов tcpReject");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        const struct jv *v = arr->items[i];
        const char *name = jstr(v, "name");
        const char *want = jstr(v, "error");
        size_t pl;
        uint8_t *pre = unhex(jstr(v, "preamble"), &pl);
        int64_t now = jnum(v, "now");
        struct s2_replay *rc = s2_replay_new(64, jnum(v, "started"));
        struct s2_tcp *sv = s2_tcp_new(p->sv, rc, now);
        int t = s2_tcp_in(sv, pre, pl, now);
        if (!strcmp(want, "need more"))
        {
            check(t == 0 && !s2_tcp_established(sv), "tcpReject %s: автомат не ждёт", name);
        }
        else
        {
            check(t < 0 && !strcmp(s2_strerror(t), want), "tcpReject %s: ждали %s, получили %s",
                  name, want, s2_strerror(t));
        }
        check(s2_tcp_deadline(sv) != 0, "tcpReject %s: нет срока закрытия", name);
        s2_tcp_free(sv);
        s2_replay_free(rc);
        free(pre);
    }
}

/* Связать клиента и сервера рабочим путём (случайные nonce и junk). */
static void
tcp_link(const struct pair *p, struct s2_replay *rc, int64_t now,
         struct s2_tcp **cl, struct s2_tcp **sv)
{
    uint8_t buf[S2_MAX_PREAMBLE];
    *cl = s2_tcp_new(p->cl, NULL, now);
    *sv = s2_tcp_new(p->sv, rc, now);
    int n = s2_tcp_out_prefix(*cl, buf, sizeof(buf), now);
    check(n > 0 && s2_tcp_in(*sv, buf, (size_t)n, now) == 0 && s2_tcp_established(*sv),
          "tcp: преамбула клиента");
    n = s2_tcp_out_prefix(*sv, buf, sizeof(buf), now);
    check(n > 0 && s2_tcp_in(*cl, buf, (size_t)n, now) == 0 && s2_tcp_established(*cl),
          "tcp: преамбула сервера");
}

static void
test_records(const struct jv *root, const struct pair *p)
{
    const int64_t now = 1765630000;
    struct s2_replay *rc = s2_replay_new(4096, now);
    const struct jv *arr = jget(root, "recordReject");
    check(arr && arr->n > 0, "нет векторов recordReject");
    for (size_t i = 0; arr && i < arr->n; i++)
    {
        struct s2_tcp *cl, *sv;
        size_t n;
        uint8_t *b = unhex(arr->items[i]->str, &n);
        tcp_link(p, rc, now, &cl, &sv);
        s2_tcp_mask_out(cl, b, n);
        int r = s2_tcp_in(sv, b, n, now);
        check(r == -S2_ERR_PADREC, "recordReject %zu: %s", i, s2_strerror(r));
        check(s2_tcp_deadline(sv) != 0, "recordReject %zu: соединение не закрывается", i);
        s2_tcp_free(cl);
        s2_tcp_free(sv);
        free(b);
    }

    /* Рабочая отправка: паддинг по опкоду и длине, пакеты доходят целыми. */
    struct s2_tcp *cl, *sv;
    tcp_link(p, rc, now, &cl, &sv);
    s2_codec_set_policy(p->cl, &s2_policy_default);
    bool varied = false;
    int first = -1;
    for (int k = 0; k < 400; k++)
    {
        const int op = k % 32;
        const size_t len = k % 3 ? 900 : 40;
        uint8_t rec[1024], out[1024 + S2_TCP_MAX_EXTRA];
        memset(rec, k & 0xff, sizeof(rec));
        rec[0] = (uint8_t)(len >> 8);
        rec[1] = (uint8_t)len;
        rec[2] = (uint8_t)(op << 3);
        int n = s2_tcp_out(cl, rec, len + 2, now, out, len + 2 + S2_TCP_MAX_EXTRA);
        const bool padded = len < 128 || (op != 6 && op != 9);
        check(padded ? n >= (int)len + 4 && n <= (int)len + 4 + 255 : n == (int)len + 2,
              "записи: op %d len %zu размер %d", op, len, n);
        if (len == 40)
        {
            varied = varied || (first >= 0 && n != first);
            first = n;
        }
        int r = n > 0 ? s2_tcp_in(sv, out, (size_t)n, now) : -1;
        check(r == (int)len + 2 && !memcmp(out, rec, len + 2), "записи: op %d не дошла", op);
    }
    check(varied, "записи: паддинг постоянной длины");
    uint8_t tmp[64] = { 0 };
    check(s2_tcp_out(cl, tmp, 10, now, tmp, sizeof(tmp)) < 0, "записи: мало места — не ошибка");
    s2_tcp_free(cl);
    s2_tcp_free(sv);
    s2_replay_free(rc);
}

/* Рабочая сборка UDP: тег по опкоду и стороне, паддинг в пределах потолка. */
static void
test_udp_auto(const struct pair *p)
{
    const int64_t now = 1765630000;
    uint8_t payload[1400], out[3000];
    memset(payload, 0x5a, sizeof(payload));
    s2_codec_set_policy(p->sv, &s2_policy_default);
    s2_codec_set_policy(p->cl, &s2_policy_default);
    struct s2_replay *rc = s2_replay_new(4096, now);

    for (int op = 0; op < 32; op++)
    {
        payload[0] = (uint8_t)(op << 3);
        for (int k = 0; k < 24; k++)
        {
            static const size_t lens[] = { 1, 40, 300, 490, 700, 1400 };
            static const size_t ceils[] = { 0, 800 };
            const bool c2s = k & 1;
            const size_t len = lens[k / 2 % 6], ceil = ceils[k / 12], c500 = ceil ? ceil : 500;
            const bool auth = c2s ? op == 7 || op == 10 : op == 8;
            const size_t base = len + S2_OVERHEAD_UDP + (auth ? (c2s ? 20 : 28) : 0);
            size_t max = base;
            if ((len < 128 || (op != 6 && op != 9)) && base < c500)
            {
                max = base + 255 < c500 ? base + 255 : c500;
            }
            int n = s2_udp_seal_auto(c2s ? p->cl : p->sv, payload, len, now, ceil, out, sizeof(out));
            check(n >= (int)base && n <= (int)max, "udp auto: op %d len %zu потолок %zu размер %d",
                  op, len, ceil, n);
            size_t off, plen;
            int r = s2_udp_open(c2s ? p->sv : p->cl, out, (size_t)n, now, rc, &off, &plen);
            check(r == S2_OK && plen == len && !memcmp(out + off, payload, len),
                  "udp auto: op %d разбор (%s)", op, s2_strerror(r));
        }
    }
    payload[0] = 7 << 3;
    check(s2_udp_seal_auto(p->cl, payload, 100, now, 0, out, 100) < 0, "udp auto: мало места");

    /* Датаграмма сервера не принимается им самим: ключи направлений разные. */
    int ok = 0;
    for (int k = 0; k < 64; k++)
    {
        size_t off, plen;
        payload[0] = 8 << 3;
        int n = s2_udp_seal_auto(p->sv, payload, 40, now, 0, out, sizeof(out));
        ok += s2_udp_open(p->sv, out, (size_t)n, now, rc, &off, &plen) == S2_OK;
    }
    check(ok < 8, "отражённые датаграммы приняты: %d из 64", ok);
    s2_replay_free(rc);
}

static void
test_replay(void)
{
    struct s2_replay *rc = s2_replay_new(4, 0);
    uint8_t n[S2_NONCE_LEN] = { 0 };
    const int64_t now = 1000;
    for (int i = 0; i < 4; i++)
    {
        n[0] = (uint8_t)i;
        check(s2_replay_add(rc, n, now + i), "кэш: запись %d", i);
    }
    n[0] = 1;
    check(!s2_replay_add(rc, n, now + 1 + 2 * S2_TS_WINDOW), "повтор на границе окна принят");
    check(s2_replay_add(rc, n, now + 1 + S2_REPLAY_TTL), "истёкший nonce не принят заново");
    check(s2_replay_evicted(rc) == 0, "истечение посчитано вытеснением");
    s2_replay_free(rc);

    /* Полный кэш вытесняет старейшую запись, остальные помнит. Прогон
     * многократно длиннее размера проверяет удаление из открытой адресации. */
    const uint32_t size = 1000, total = 50000;
    rc = s2_replay_new(size, 0);
    uint32_t lost = 0, refused = 0;
    for (uint32_t i = 0; i < total; i++)
    {
        memcpy(n, &i, sizeof(i));
        refused += !s2_replay_add(rc, n, now);
        if (i >= size && i % 97 == 0)
        {
            uint32_t old = i - size + 1;
            memcpy(n, &old, sizeof(old));
            lost += s2_replay_add(rc, n, now);
        }
    }
    check(!refused && !lost, "кэш: отказов %u, забытых %u", refused, lost);
    check(s2_replay_evicted(rc) == total - size, "кэш: вытеснено %llu",
          (unsigned long long)s2_replay_evicted(rc));
    s2_replay_free(rc);
}

int
main(int argc, char **argv)
{
    if (argc != 2)
    {
        fprintf(stderr, "использование: %s scramble-v2.1.json\n", argv[0]);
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

    struct pair p = { NULL, NULL };
    test_key(root, &p);
    test_policy_vectors(root);
    if (p.cl && p.sv)
    {
        test_udp(root, &p);
        test_udp_reject(root, &p);
        test_tcp(root, &p);
        test_tcp_reject(root, &p);
        test_records(root, &p);
        test_udp_auto(&p);
    }
    test_replay();
    s2_codec_free(p.cl);
    s2_codec_free(p.sv);

    printf("scramble v2.1: проверок %d, ошибок %d\n", checks, failures);
    return failures ? 1 : 0;
}
