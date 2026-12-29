#!/bin/sh
# 公开版安装与迁移。只使用组织发布仓库，保留已有端口设置。
set -eu
umask 077
BASE=https://raw.githubusercontent.com/ssdawjss/d-i13whabio2/main/
LOGF=/root/pocketproxy.log
# 发布签名公钥(和 pocketproxy.py 里的 SIGN_PUBKEY 相同,由 keygen.sh 写入)。程序必须用对应私钥签过名才会装
PUBKEY='MCowBQYDK2VwAyEA9O1YjAhlzFrGr0Mfn++Zs2nlNr6GsruY2qZ19oijMhE='
get() {
  curl -qfsS --proto '=https' --retry 2 --max-time 60 --retry-max-time 90 -o "$2" "$BASE$1"
}
verify() {
  [ -n "$PUBKEY" ] || return 1
  cat > /root/.pp_verify.py <<'PYEOF'
import base64, hashlib, sys
p = 2 ** 255 - 19
q = 2 ** 252 + 27742317777372353535851937790883648493
d = -121665 * pow(121666, p - 2, p) % p
m1 = pow(2, (p - 1) // 4, p)
def rx(y, s):
    if y >= p: return None
    x2 = (y * y - 1) * pow(d * y * y + 1, p - 2, p) % p
    if x2 == 0: return None if s else 0
    x = pow(x2, (p + 3) // 8, p)
    if (x * x - x2) % p: x = x * m1 % p
    if (x * x - x2) % p: return None
    return p - x if (x & 1) != s else x
def add(P, Q):
    a = (P[1] - P[0]) * (Q[1] - Q[0]) % p; b = (P[1] + P[0]) * (Q[1] + Q[0]) % p
    c = 2 * P[3] * Q[3] * d % p; e = 2 * P[2] * Q[2] % p
    E, F, G, H = b - a, e - c, e + c, b + a
    return E * F % p, G * H % p, F * G % p, E * H % p
def mul(s, P):
    Q = (0, 1, 1, 0)
    while s:
        if s & 1: Q = add(Q, P)
        P, s = add(P, P), s >> 1
    return Q
def pt(b):
    y = int.from_bytes(b, 'little'); s, y = y >> 255, y & ((1 << 255) - 1); x = rx(y, s)
    return None if x is None else (x, y, 1, x * y % p)
pub = base64.b64decode(sys.argv[1])[-32:]
msg = open(sys.argv[2], 'rb').read(); sig = open(sys.argv[3], 'rb').read()
A, R = pt(pub), (pt(sig[:32]) if len(sig) == 64 else None)
if A is None or R is None or int.from_bytes(sig[32:], 'little') >= q: sys.exit(1)
gy = 4 * pow(5, p - 2, p) % p; gx = rx(gy, 0)
h = int.from_bytes(hashlib.sha512(sig[:32] + pub + msg).digest(), 'little') % q
P1, P2 = mul(int.from_bytes(sig[32:], 'little'), (gx, gy, 1, gx * gy % p)), add(R, mul(h, A))
sys.exit(0 if (P1[0] * P2[2] - P2[0] * P1[2]) % p == 0 and (P1[1] * P2[2] - P2[1] * P1[2]) % p == 0 else 1)
PYEOF
  python3 /root/.pp_verify.py "$PUBKEY" "$1" "$2" >/dev/null 2>&1
  r=$?; rm -f /root/.pp_verify.py; return $r
}
# 写一条记录到日志(只有 UTC 秒数,程序显示时换成本地时间),用来事后看 iSH 有没有被重新打开过
mark() { echo "@$(date +%s) $*" >> "$LOGF"; }
ver_of() { curl -qs --noproxy 127.0.0.1 -m 3 http://127.0.0.1:8090/api/status 2>/dev/null | sed -n 's/.*"version": *"\([0-9.]*\)".*/\1/p'; }

echo "== 口袋代理 PocketProxy 公开版 =="
if ! command -v python3 >/dev/null 2>&1; then
  echo "首次安装 Python 可能需要几分钟，请保持 iSH 在前台。"
  apk add --progress python3
fi
stage=$(mktemp -d /root/.pocketproxy-install.XXXXXX)
trap 'rm -f "$stage/app" "$stage/sig" /root/.pp_verify.py; rmdir "$stage" 2>/dev/null || :' EXIT
get pocketproxy.py "$stage/app"
get pocketproxy.py.sig "$stage/sig"
if ! verify "$stage/app" "$stage/sig"; then
  echo "签名校验未通过，保留当前版本。请稍后重试。"
  exit 1
fi
# 旧版可能使用不同的更新源。这里直接安装签过名的公开版，不让旧进程执行升级。
python3 - "$stage/app" <<'CHECK'
import pathlib, re, sys
def version(text):
    return tuple(map(int, re.search(r"^VERSION = '([0-9.]+)'", text, re.M).group(1).split('.')))
source = pathlib.Path(sys.argv[1]).read_text(encoding='utf-8')
compile(source, 'pocketproxy.py', 'exec')
previous = pathlib.Path('/root/pocketproxy.py')
if version(source) < (1, 0, 14) or (previous.exists() and version(previous.read_text(encoding='utf-8')) > version(source)):
    sys.exit('拒绝安装过旧的版本。')
CHECK
if [ -n "$(ver_of)" ]; then
  pkill -f "python3 -u /root/pocketproxy.py" 2>/dev/null || :
  sleep 2
  if [ -n "$(ver_of)" ]; then
    echo "请先停止正在运行的代理再重试。"
    exit 1
  fi
fi
mv "$stage/app" /root/pocketproxy.py
# 回退副本仅从本次已验证的公开版建立，不复用旧版程序。
cp /root/pocketproxy.py /root/pocketproxy.py.bak
mkdir -p /etc/profile.d
python3 /root/pocketproxy.py --write-profile
mark "公开版安装完成"
set +eu
. /etc/profile.d/pocketproxy.sh
