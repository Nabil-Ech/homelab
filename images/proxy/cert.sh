#!/bin/sh
# A lab certificate that nobody has signed: browsers warn about it, curl needs -k
[ -f /etc/nginx/cert.pem ] || openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
  -subj "/CN=www.acme.lab" -addext "subjectAltName=DNS:www.acme.lab" \
  -keyout /etc/nginx/key.pem -out /etc/nginx/cert.pem 2>/dev/null
