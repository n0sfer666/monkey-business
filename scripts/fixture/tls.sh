#!/bin/sh
set -eu

dir="$1"
[ -s "$dir/srv.crt" ] && [ -s "$dir/srv.key" ] && [ -s "$dir/ca.crt" ] && exit 0
command -v openssl >/dev/null 2>&1 || { echo "error: фикстуре нужен openssl" >&2; exit 1; }
mkdir -p "$dir"
chmod 700 "$dir"
cd "$dir"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=monkey-business dev fixture CA" \
	-addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
	-keyout ca.key -out ca.crt 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=10.0.2.2" -keyout srv.key -out srv.csr 2>/dev/null
printf '%s\n' "basicConstraints=CA:FALSE" "keyUsage=critical,digitalSignature,keyEncipherment" \
	"extendedKeyUsage=serverAuth" "subjectAltName=IP:10.0.2.2,IP:127.0.0.1" >srv.ext
openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 825 -extfile srv.ext \
	-out srv.crt 2>/dev/null
rm -f srv.csr srv.ext ca.srl
echo ">> фикстура: выпущен тестовый CA стенда ($dir)"
