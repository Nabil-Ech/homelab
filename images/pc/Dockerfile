FROM nicolaka/netshoot:latest
RUN apk add --no-cache samba-client krb5 \
 && sed -i 's|mv -f "$RESOLV_CONF.$$" "$RESOLV_CONF"|cat "$RESOLV_CONF.$$" > "$RESOLV_CONF"|' /usr/share/udhcpc/default.script
COPY krb5.conf /etc/krb5.conf
COPY start.sh /start.sh
RUN chmod +x /start.sh
ENTRYPOINT ["/start.sh"]
