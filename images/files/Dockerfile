FROM dockurr/samba:latest
RUN apk add --no-cache openssh \
 && ssh-keygen -A \
 && adduser -D -u 2000 admin && echo 'admin:admin' | chpasswd
COPY start.sh /start.sh
RUN chmod +x /start.sh
ENTRYPOINT ["/start.sh"]
