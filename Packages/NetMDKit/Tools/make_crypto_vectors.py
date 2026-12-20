#!/usr/bin/env python3
"""Testvektoren für die NetMD-Kryptografie, unabhängig von CommonCrypto erzeugt.

Folgt Schritt für Schritt dem JS-Code aus netmd-js (netmd-interface.ts: retailmac,
setupDownload, commitTrack; encrypt-generator.ts) und nutzt für DES/3DES das System-openssl
(LibreSSL unter /usr/bin/openssl)."""
import hashlib
import subprocess

OPENSSL = "/usr/bin/openssl"


def enc(cipher, key, data, iv=None, decrypt=False):
    args = [OPENSSL, "enc", "-" + cipher, "-K", key.hex(), "-nopad"]
    if iv is not None:
        args += ["-iv", iv.hex()]
    if decrypt:
        args.append("-d")
    return subprocess.run(args, input=data, capture_output=True, check=True).stdout


def retailmac(key, value, iv=bytes(8)):
    # step1: DES-CBC mit der ersten Schlüsselhälfte über alles außer dem letzten Block;
    # crypto-js hängt einen Pkcs7-Block an, der abgeschnitten wird -> letzter echter Block.
    beginning, end = value[:-8], value[-8:]
    iv2 = enc("des-cbc", key[:8], beginning, iv)[-8:] if beginning else iv
    # step2: TripleDES (K1|K2|K1) CBC über den letzten Block, erste 8 Bytes.
    return enc("des-ede-cbc", key, end, iv2)[:8]


root_key = bytes.fromhex("123456789abcdef00fedcba987654321")
host_nonce = bytes.fromhex("0001020304050607")
dev_nonce = bytes.fromhex("f0e1d2c3b4a59687")
content_id = bytes.fromhex("010f50000004000000 48a28d3e1a3b0c44af2fa0".replace(" ", ""))
kek = bytes.fromhex("14e3834ee2d3cca5")

print("# Bekannter DES-Vektor (NBS): Schlüssel 0123456789abcdef, Klartext 'Now is t'")
print("des_ecb_now_is_t =", enc("des-ecb", bytes.fromhex("0123456789abcdef"), b"Now is t").hex())

session_key = retailmac(root_key, host_nonce + dev_nonce)
print("session_key =", session_key.hex())

setup_arg = enc("des-cbc", session_key, bytes([1, 1, 1, 1]) + content_id + kek, bytes(8))
print("setup_download_arg =", setup_arg.hex())

auth = enc("des-ecb", session_key, bytes(8))
print("commit_auth =", auth.hex())

raw_key = bytes.fromhex("0011223344556677")
packet_key = enc("des-ecb", kek, raw_key, decrypt=True)
print("packet_key =", packet_key.hex())

data = bytes((i * 7 + 3) & 0xFF for i in range(5000))
padded = data + bytes(6144 - len(data))  # auf 3 Frames zu 2048 Bytes
stream = enc("des-cbc", raw_key, padded, bytes(8))
print("stream_len =", len(stream))
print("stream_head =", stream[:16].hex())
print("stream_tail =", stream[-16:].hex())
print("stream_sha256 =", hashlib.sha256(stream).hexdigest())

# MAC mit mehreren Blöcken am Anfang (prüft die CBC-Kette in step1)
long_value = bytes(range(32))
print("retailmac_32 =", retailmac(root_key, long_value).hex())

# Antwort von sendTrack: 32 Bytes, mit dem Sitzungsschlüssel verschlüsselt
reply_plain = b"UUID1234" + bytes(4) + b"CCID-0123456789ABCDE" + bytes(0)
reply_plain = reply_plain + bytes(32 - len(reply_plain))
print("reply_plain =", reply_plain.hex())
print("reply_encrypted =", enc("des-cbc", session_key, reply_plain, bytes(8)).hex())
