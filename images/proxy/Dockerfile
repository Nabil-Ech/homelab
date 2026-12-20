# Reverse proxy: nginx + sshd (admin/admin) + a self-signed certificate made at first start
FROM acme/web:latest
RUN apk add --no-cache openssl
COPY cert.sh /docker-entrypoint.d/05-cert.sh
RUN chmod +x /docker-entrypoint.d/05-cert.sh
