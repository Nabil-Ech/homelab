FROM nginx:alpine
RUN apk add --no-cache openssh \
 && ssh-keygen -A \
 && adduser -D -u 2000 admin && echo 'admin:admin' | chpasswd
COPY sshd.sh /docker-entrypoint.d/10-sshd.sh
COPY index.html /usr/share/nginx/html/index.html
RUN chmod +x /docker-entrypoint.d/10-sshd.sh
