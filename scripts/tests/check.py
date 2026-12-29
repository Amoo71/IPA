"""Checks the passkeys made by the app's code with an independent library, the way a website would."""
import base64, hashlib, json, sys
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

def cbor(b, i=0):
    t, n = b[i] >> 5, b[i] & 31; i += 1
    if n == 24: n = b[i]; i += 1
    elif n == 25: n = b[i] << 8 | b[i + 1]; i += 2
    if t == 0: return n, i
    if t == 1: return -1 - n, i
    if t == 2: return b[i:i + n], i + n
    if t == 3: return b[i:i + n].decode(), i + n
    if t == 5:
        o = {}
        for _ in range(n): k, i = cbor(b, i); o[k], i = cbor(b, i)
        return o, i
    raise ValueError(t)

ch = base64.urlsafe_b64encode(bytes(range(32))).rstrip(b"=").decode()
for p in json.load(open(sys.argv[1] + "/passkeys.json")):
    d = {k: base64.b64decode(v) for k, v in p.items() if k != "alg"}
    c = json.loads(d["client"]); assert c == {"type": "webauthn.create", "challenge": ch, "origin": "https://login.example.com", "crossOrigin": False}
    c = json.loads(d["client2"]); assert c["type"] == "webauthn.get" and c["challenge"] == ch
    att, end = cbor(d["att"]); assert end == len(d["att"]) and att["fmt"] == "none" and att["attStmt"] == {}
    a = att["authData"]; rp = hashlib.sha256(b"example.com").digest()
    assert a[:32] == rp and a[32] == 0x45 and d["auth"][:32] == rp and d["auth"][32] == 0x05
    n = a[53] << 8 | a[54]; assert a[55:55 + n] == d["id"]
    key, end = cbor(a, 55 + n); assert end == len(a) and key[3] == p["alg"]
    msg = d["auth"] + hashlib.sha256(d["client2"]).digest()
    if p["alg"] == -7:
        assert key[1] == 2 and key[-1] == 1
        pub = ec.EllipticCurvePublicNumbers(int.from_bytes(key[-2], "big"), int.from_bytes(key[-3], "big"), ec.SECP256R1()).public_key()
        pub.verify(d["sig"], msg, ec.ECDSA(hashes.SHA256()))
        assert pub.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo) == d["spki"]
        print("ok    ES256 passkey accepted")
    else:
        assert key[1] == 7 and len(key[-1]) == 1952 and len(d["sig"]) == 3309
        try:
            from cryptography.hazmat.primitives.asymmetric import mldsa
            mldsa.MLDSA65PublicKey.from_public_bytes(key[-1]).verify(d["sig"], msg)
            print("ok    ML-DSA-65 passkey accepted")
        except ImportError: print("ok    ML-DSA-65 passkey, sizes only")
