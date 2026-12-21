/*
 * Счётчик вызовов RAND_bytes в процессе OpenVPN (LD_PRELOAD) для tunnel.sh.
 *
 * Зачем: в 2.1.1 сервер v2.1 под потоком данных тянул до шести случайных чисел
 * на каждый пакет (get_random в ssl.c до проверки, есть ли что отправлять), и
 * скорость падала почти вдвое. Туннель в CI ограничен netem до 40 Мбит, поэтому
 * лишнюю нагрузку на CPU он не видит, а замер скорости на раннере шумный.
 * Число вызовов на пакет детерминировано: tunnel.sh сравнивает его с порогом.
 *
 * Вызов из openvpn в libcrypto идёт через PLT, поэтому подмена его видит; внутренние
 * вызовы самого OpenSSL (рукопожатие) не считаются — они и не на каждый пакет.
 * Итог пишется при выходе (OpenVPN завершается по SIGTERM штатно) в $RANDCOUNT_FILE.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static atomic_ulong calls;

int
RAND_bytes(unsigned char *buf, int num)
{
    static int (*real)(unsigned char *, int);
    if (!real)
    {
        real = (int (*)(unsigned char *, int))dlsym(RTLD_NEXT, "RAND_bytes");
        if (!real)
        {
            abort();
        }
    }
    atomic_fetch_add(&calls, 1);
    return real(buf, num);
}

__attribute__((destructor)) static void
dump(void)
{
    const char *path = getenv("RANDCOUNT_FILE");
    if (!path)
    {
        return;
    }
    char line[32];
    int n = snprintf(line, sizeof(line), "%lu\n", (unsigned long)atomic_load(&calls));
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0)
    {
        if (write(fd, line, (size_t)n) != n)
        {
            /* прочитать будет нечего — tunnel.sh упадёт с понятной причиной */
        }
        close(fd);
    }
}
