#!/usr/bin/env python3
"""Что видно снаружи: размеры, пинги и ответы на активные зонды.

Аргумент: путь к openvpn. Нужен root (серверу — tun). Сравнивает обычный OpenVPN и
scramble v2.1 на 127.0.0.1 через записывающий ретранслятор. Падает, если
вернулся один из признаков, из-за которых v2 заменили: ровные пинги, размеры
рукопожатия OpenVPN, ответ зонду, разный срок закрытия чужого TCP.

Это не проверка против DPI оператора: только loopback, без потерь.
"""
import base64, collections, os, secrets, select, socket, statistics, subprocess, sys, tempfile, threading, time

OVPN = os.path.realpath(sys.argv[1])
os.chdir(tempfile.mkdtemp())
newkey = lambda: base64.urlsafe_b64encode(secrets.token_bytes(32)).decode().rstrip('=')
KEY, KEY2 = newkey(), newkey()
SCR = {'none': [], 'v21': ['--scramble', 'v2.1', KEY], 'v21-other': ['--scramble', 'v2.1', KEY2]}
SP, PP, FLOWS, DUR = 31294, 31300, 12, 50
bad = []


def sh(*a):
    subprocess.run(a, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def keys():
    ec = ['-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1']
    sh('openssl', 'req', '-x509', *ec, '-nodes', '-days', '2', '-subj', '/CN=ca', '-keyout', 'ca.key',
       '-out', 'ca.crt', '-addext', 'basicConstraints=critical,CA:TRUE')
    for n in ('server', 'client'):
        sh('openssl', 'req', *ec, '-nodes', '-subj', '/CN=' + n, '-keyout', n + '.key', '-out', n + '.csr')
        open(n + '.ext', 'w').write(f'keyUsage=digitalSignature\nextendedKeyUsage={n}Auth\n')
        sh('openssl', 'x509', '-req', '-in', n + '.csr', '-CA', 'ca.crt', '-CAkey', 'ca.key', '-CAcreateserial',
           '-days', '2', '-extfile', n + '.ext', '-out', n + '.crt')
    sh(OVPN, '--genkey', 'tls-crypt-v2-server', 'tcs.key')
    sh(OVPN, '--tls-crypt-v2', 'tcs.key', '--genkey', 'tls-crypt-v2-client', 'tcc.key')


def start(name, args):
    f = open(name, 'w')
    return subprocess.Popen([OVPN, '--ca', 'ca.crt', '--verb', '3', '--data-ciphers', 'AES-256-GCM', *args],
                            stdout=f, stderr=f)


def server(mode, proto, port=SP):
    p = start(f'srv-{mode}-{proto}-{port}.log', [
        '--dev', f'tunm{port % 100}', '--dev-type', 'tun', '--mode', 'server', '--tls-server', '--topology', 'subnet',
        '--ifconfig', f'10.97.{port % 100}.1', '255.255.255.0',
        '--ifconfig-pool', f'10.97.{port % 100}.10', f'10.97.{port % 100}.90', '--duplicate-cn', '--dh', 'none',
        '--cert', 'server.crt', '--key', 'server.key', '--tls-crypt-v2', 'tcs.key', '--local', '127.0.0.1',
        '--port', str(port), '--proto', 'udp' if proto == 'udp' else 'tcp-server', '--keepalive', '10', '60', *SCR[mode]])
    time.sleep(2)
    return p


def client(mode, proto, port, tag):
    return start(f'cli-{tag}.log', [
        '--dev', 'null', '--client', '--ifconfig-noexec', '--route-noexec', '--remote-cert-tls', 'server', '--nobind',
        '--cert', 'client.crt', '--key', 'client.key', '--tls-crypt-v2', 'tcc.key', '--remote', '127.0.0.1', str(port),
        '--proto', 'udp' if proto == 'udp' else 'tcp-client', '--ping', '10', *SCR[mode]])


def relay(proto, rec, stop, lport):
    add = lambda c2s, d: rec.append((time.time(), c2s, d))
    up = None
    if proto == 'udp':
        a = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); a.bind(('127.0.0.1', lport))
        b = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); b.connect(('127.0.0.1', SP))
        while not stop.is_set():
            for s in select.select([a, b], [], [], .2)[0]:
                try:
                    d, frm = s.recvfrom(65535)
                except OSError:
                    continue
                add(s is a, d)
                if s is a:
                    up = frm; b.send(d)
                elif up:
                    a.sendto(d, up)
        return
    l = socket.create_server(('127.0.0.1', lport)); l.settimeout(10)
    a, _ = l.accept(); b = socket.create_connection(('127.0.0.1', SP))
    for s in (a, b):
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    while not stop.is_set():
        for s in select.select([a, b], [], [], .2)[0]:
            try:
                d = s.recv(65535)
            except OSError:
                return
            if not d:
                return
            for i in range(0, len(d), 1400):
                add(s is a, d[i:i + 1400])
            (b if s is a else a).sendall(d)


def capture(mode, proto, flows=FLOWS, dur=DUR):
    sv, stop = server(mode, proto), threading.Event()
    recs, cl = [[] for _ in range(flows)], []
    for i, r in enumerate(recs):
        threading.Thread(target=relay, args=(proto, r, stop, PP + i), daemon=True).start()
        time.sleep(.1)
        cl.append(client(mode, proto, PP + i, f'{mode}-{proto}-{i}'))
        time.sleep(.2)
    time.sleep(dur)
    up = sum('Initialization Sequence Completed' in open(f'cli-{mode}-{proto}-{i}.log').read() for i in range(flows))
    stop.set()
    for c in cl:
        c.kill()
    sv.kill(); sv.wait(); time.sleep(.5)
    if up != flows:
        print(open(f'cli-{mode}-{proto}-0.log').read()[-3000:])
        sys.exit(f'!!! {mode}/{proto}: подключились {up} из {flows}')
    return recs


def sizes(rec, shift=0):
    """(направление, длина) первых 30 пакетов, кроме первого в каждую сторону."""
    seen, out = set(), []
    for _, c, d in rec[:30]:
        if c in seen:
            out.append((c, len(d) - shift))
        seen.add(c)
    return collections.Counter(out)


def pings(recs):
    gaps, lens = [], []
    for rec in recs:
        q = [(t, len(d)) for t, c, d in rec if c and t - rec[0][0] > 6]
        gaps += [b[0] - a[0] for a, b in zip(q, q[1:]) if b[0] - a[0] > 1]
        lens += [n for _, n in q]
    return gaps, lens


def passive():
    for proto in ('udp', 'tcp'):
        plain, v = capture('none', proto), capture('v21', proto)
        ref = sizes(plain[0])
        for name, recs in (('обычный', plain), ('v2.1', v)):
            shift = 15 if proto == 'udp' and recs is v else 0
            sim = [sum((ref & sizes(r, shift)).values()) / sum(ref.values()) for r in recs]
            gaps, lens = pings(recs)
            first = [len(next(d for _, c, d in r if c)) for r in recs]
            hs = [sum(1 for t, _, _ in r if t - r[0][0] < 3) for r in recs]
            print(f'{name}/{proto}: размеры пакетов 2–30 как у OpenVPN {min(sim):.0%}–{max(sim):.0%}; '
                  f'первый пакет {min(first)}–{max(first)}; пакетов за 3 с {min(hs)}–{max(hs)}; '
                  f'пинг {min(lens)}–{max(lens)} байт, интервал {statistics.mean(gaps):.1f} ± '
                  f'{statistics.pstdev(gaps):.1f} с', flush=True)
        if max(sim) > .6:
            bad.append(f'{proto}: размеры рукопожатия узнаются ({max(sim):.0%})')
        if statistics.pstdev(gaps) < 1 or len(set(lens)) < 10:
            bad.append(f'{proto}: пинги ровные')


def tcp_probe(res, name, data, again=None):
    t = time.time()
    s = socket.create_connection(('127.0.0.1', SP)); s.settimeout(.5)
    got, end, nxt = 0, 'открыто', t + 1
    if data:
        s.sendall(data)
    while time.time() - t < 75:
        try:
            d = s.recv(4096)
            if not d:
                end = 'FIN'; break
            got += len(d)
        except socket.timeout:
            pass
        except OSError:
            end = 'RST'; break
        if again and time.time() > nxt:
            try:
                s.sendall(again)
            except OSError:
                end = 'RST'; break
            nxt = time.time() + 1
    res.setdefault(name, []).append((end, round(time.time() - t, 1), got))


def ask_udp(port, dgrams):
    q = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); q.connect(('127.0.0.1', port)); q.settimeout(2)
    n = 0
    for d in dgrams:
        q.send(d)
    try:
        while True:
            q.recv(4096); n += 1
    except OSError:
        return n


def record(proto):
    """Сервер остаётся жить: повтор записи идёт тому же процессу."""
    sv, stop, rec = server('v21', proto), threading.Event(), []
    threading.Thread(target=relay, args=(proto, rec, stop, PP), daemon=True).start()
    time.sleep(.3)
    c = client('v21', proto, PP, 'probe-' + proto); time.sleep(4); c.kill(); stop.set()
    return sv, [d for _, c2s, d in rec if c2s]


def active():
    sv, rec = record('tcp')
    pre = b''.join(rec)[:1400]
    nb = server('v21-other', 'tcp', SP + 1)   # соседний инстанс: у него свой ключ
    s = socket.create_connection(('127.0.0.1', SP + 1)); s.settimeout(3); s.sendall(pre)
    try:
        n = len(s.recv(4096))
    except OSError:
        n = 0
    nb.kill()
    print('TCP: повтор записи соседнему инстансу — ответ', n, 'байт')
    if n:
        bad.append('tcp: соседний инстанс ответил на повтор')
    res, th = {}, []
    for _ in range(4):
        for a in (('тишина', b''), ('20 байт мусора', secrets.token_bytes(20)), ('600 байт мусора', secrets.token_bytes(600)),
                  ('мусор каждую секунду', secrets.token_bytes(600), secrets.token_bytes(50)), ('повтор записи', pre),
                  ('HTTP', b'GET / HTTP/1.1\r\nHost: a\r\n\r\n'), ('TLS', b'\x16\x03\x01\x02\x00' + secrets.token_bytes(500))):
            th.append(threading.Thread(target=tcp_probe, args=(res, *a))); th[-1].start(); time.sleep(.02)
    for t in th:
        t.join()
    for k, v in res.items():
        print(f'TCP, {k}: {v}')
    every = [x for v in res.values() for x in v]
    times = [x[1] for x in every]
    # Зонд, который досылает мусор раз в секунду, может попасть отправкой в
    # момент закрытия: на данные после FIN ядро сервера по TCP отвечает RST, и
    # recv отдаёт ECONNRESET вместо EOF (1 случай из 4 в CI). Это не признак
    # сервера: если бы он рвал соединения сам, RST увидели бы и остальные шесть
    # зондов без досылки. Сроки закрытия и «ни байта в ответ» проверяются и для него.
    late_rst = {'мусор каждую секунду'}
    if any((x[0] != 'FIN' and not (k in late_rst and x[0] == 'RST')) or x[2]
           for k, v in res.items() for x in v):
        bad.append('tcp: зонд получил байты, RST или не был закрыт')
    if max(times) - min(times) > 2.5 or not 18 <= min(times) <= max(times) <= 58:
        bad.append(f'tcp: сроки закрытия {min(times)}–{max(times)} с')
    sv.kill(); sv.wait(); time.sleep(.5)

    sv, rec = record('udp')
    nb = server('v21-other', 'udp', SP + 1)
    n = ask_udp(SP + 1, rec[:1]); nb.kill()
    junk = [secrets.token_bytes(secrets.randbelow(1200) + 1) for _ in range(5000)]
    m = ask_udp(SP, rec + junk)
    print(f'UDP: соседнему инстансу — ответов {n}; повтор всей записи и 5000 датаграмм мусора — ответов {m}')
    if n or m:
        bad.append('udp: зонд получил ответ')
    sv.kill()


keys()
passive()
active()
if bad:
    sys.exit('!!! ' + '; '.join(bad))
print('### scramble v2.1 measure: OK')
