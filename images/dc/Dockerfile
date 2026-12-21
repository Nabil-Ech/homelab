# Domain controller: Samba AD + sshd (admin/admin)
FROM public.ecr.aws/docker/library/debian:trixie-slim
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      samba samba-ad-dc samba-ad-provision winbind krb5-user smbclient ldb-tools \
      dnsutils iproute2 iputils-ping netcat-openbsd openssh-server \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /run/sshd \
 && useradd -m -u 2000 -s /bin/bash admin && echo 'admin:admin' | chpasswd
COPY start.sh /start.sh
RUN chmod +x /start.sh
ENTRYPOINT ["/start.sh"]
