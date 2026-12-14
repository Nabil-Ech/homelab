FROM nicolaka/netshoot:latest
RUN apk add --no-cache samba-client \
 && sed -i 's|mv -f "$RESOLV_CONF.$$" "$RESOLV_CONF"|cat "$RESOLV_CONF.$$" > "$RESOLV_CONF"|' /usr/share/udhcpc/default.script
COPY start.sh /start.sh
RUN chmod +x /start.sh
ENTRYPOINT ["/start.sh"]
