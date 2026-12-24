#!/usr/bin/env python3
"""Clé piégée pour les essais : clé d'un intrus, à laquelle une clé attendue (publique seulement) est ajoutée comme sous-clé.

N'importe qui peut le faire : la signature d'attache ne vient que de l'intrus. « gpg --show-keys » affiche alors aussi
l'empreinte attendue ; seule la première ligne « fpr: » (clé principale) dit à qui est la clé. Jetable, jamais installée.
Usage : cle-piegee.py <clé attendue, binaire ou texte ; « - » : clé de l'intrus seule> <clé à écrire>
"""
import base64
import hashlib
import subprocess
import sys
import tempfile
import time


def paquets(b):
    i = 0
    while i < len(b):
        t = b[i]
        i += 1
        if t & 0x40:
            tag, n = t & 0x3F, b[i]
            i += 1
            if 192 <= n < 224:
                n = ((n - 192) << 8) + b[i] + 192
                i += 1
            elif n == 255:
                n = int.from_bytes(b[i:i + 4], "big")
                i += 4
        else:
            tag, o = (t >> 2) & 15, 1 << (t & 3)
            n = int.from_bytes(b[i:i + o], "big")
            i += o
        yield tag, b[i:i + n]
        i += n


def paquet(tag, corps):
    return bytes([0x80 | tag << 2 | 1]) + len(corps).to_bytes(2, "big") + corps


def entier(v):
    return v.bit_length().to_bytes(2, "big") + v.to_bytes((v.bit_length() + 7) // 8, "big")


def signer(genre, avant, principal, usage):
    sous = bytes([5, 2]) + instant + bytes([2, 27, usage]) + bytes([22, 33, 4]) + hashlib.sha1(cle_hachee(principal)).digest()
    entete = bytes([4, genre, 1, 8]) + len(sous).to_bytes(2, "big") + sous
    a_signer = avant + entete + b"\x04\xff" + len(entete).to_bytes(4, "big")
    s = subprocess.run(["openssl", "dgst", "-sha256", "-sign", pem], input=a_signer, capture_output=True, check=True).stdout
    ident = bytes([9, 16]) + hashlib.sha1(cle_hachee(principal)).digest()[-8:]
    return paquet(2, entete + len(ident).to_bytes(2, "big") + ident + hashlib.sha256(a_signer).digest()[:2] + entier(int.from_bytes(s, "big")))


def cle_hachee(corps):
    return b"\x99" + len(corps).to_bytes(2, "big") + corps


attendue = b"" if sys.argv[1] == "-" else open(sys.argv[1], "rb").read()
if attendue.startswith(b"-----"):
    bloc = attendue.split(b"-----END")[0].split(b"\n\n", 1)[1]
    attendue = base64.b64decode(b"".join(x for x in bloc.split(b"\n") if not x.startswith(b"=")))
cible = next((c for t, c in paquets(attendue) if t == 6), None)
instant = (int(time.time()) - 60).to_bytes(4, "big")
dossier = tempfile.TemporaryDirectory()
pem = dossier.name + "/intrus.pem"
subprocess.run(["openssl", "genrsa", "-out", pem, "2048"], check=True, capture_output=True)
module = subprocess.run(["openssl", "rsa", "-in", pem, "-noout", "-modulus"], check=True, capture_output=True, text=True).stdout
principal = b"\x04" + instant + b"\x01" + entier(int(module.strip().split("=")[1], 16)) + entier(65537)
nom = b"Intrus d'essai <intrus@example.invalid>"
sortie = paquet(6, principal) + paquet(13, nom)
sortie += signer(0x13, cle_hachee(principal) + b"\xb4" + len(nom).to_bytes(4, "big") + nom, principal, 0x03)
if cible:
    sortie += paquet(14, cible) + signer(0x18, cle_hachee(principal) + cle_hachee(cible), principal, 0x0C)
open(sys.argv[2], "wb").write(sortie)
