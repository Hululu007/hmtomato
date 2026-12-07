#!/usr/bin/env python3
"""生成 assets/auth/core.bin（鉴权核心密文）。

密钥派生必须与 lib/auth/auth_gate.dart 的 deriveKeys 逐字一致：
    material = sha256(f"{post_sig}|{self_sig}|{seed}")
    enc      = sha256(material_bytes + b"|enc")
    mac      = sha256(material_bytes + b"|mac")
    blob     = b"ZKA1" + iv(16) + hmac_sha256(mac, iv+ct)(32) + aes256cbc(enc, iv, plain)

seed 由三段分片错位拼合（lib/auth/auth_seed*.dart）：
    B[4:] + A[:4] + C[8:] + B[:4] + C[:8] + A[4:]
"""
import hashlib
import hmac
import json
import os
import subprocess
import sys

SEED_A = "q7K2mV9z"
SEED_B = "Lp4Xr8Tb"
SEED_C = "Ws3Ny6HdPq5"
SEED = SEED_B[4:] + SEED_A[:4] + SEED_C[8:] + SEED_B[:4] + SEED_C[:8] + SEED_A[4:]


def derive(post_sig: str, self_sig: str):
    material = hashlib.sha256(f"{post_sig}|{self_sig}|{SEED}".encode()).digest()
    enc = hashlib.sha256(material + b"|enc").digest()
    mac = hashlib.sha256(material + b"|mac").digest()
    return enc, mac


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: gen_auth_core.py <post_sig_hex> <self_sig_hex> [out]")
        return 2
    post_sig, self_sig = sys.argv[1].lower(), sys.argv[2].lower()
    out = sys.argv[3] if len(sys.argv) > 3 else "assets/auth/core.bin"
    plain = json.dumps(
        {
            "v": 1,
            "seed": hashlib.sha256((post_sig + self_sig + SEED).encode()).hexdigest(),
            "issued": "2026-12-08",
        },
        separators=(",", ":"),
    ).encode()
    # PKCS7 填充
    pad = 16 - len(plain) % 16
    plain_padded = plain + bytes([pad]) * pad
    iv = os.urandom(16)
    enc, mac = derive(post_sig, self_sig)
    ct = subprocess.run(
        ["openssl", "enc", "-aes-256-cbc", "-K", enc.hex(), "-iv", iv.hex(), "-nosalt"],
        input=plain_padded, capture_output=True, check=True,
    ).stdout
    tag = hmac.new(mac, iv + ct, hashlib.sha256).digest()
    blob = b"ZKA1" + iv + tag + ct
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as fh:
        fh.write(blob)
    print(f"seed={SEED} len={len(SEED)}")
    print(f"wrote {out} {len(blob)} bytes (post={post_sig[:8]}… self={self_sig[:8]}…)" )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
