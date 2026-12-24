# Home PC of a remote employee: the PC tools + an OpenVPN client. Its IP is set in the YAML (exec:).
FROM acme/pc:latest
RUN apk add --no-cache openvpn
COPY vpn-dns /usr/local/bin/vpn-dns
ENTRYPOINT ["sleep", "infinity"]
