# File server joined to the AD domain: Samba + winbind + sshd (admin/admin)
FROM public.ecr.aws/docker/library/debian:trixie-slim
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      samba winbind libnss-winbind krb5-user smbclient \
      dnsutils iproute2 iputils-ping netcat-openbsd openssh-server \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /run/sshd \
 && useradd -m -u 2000 -s /bin/bash admin && echo 'admin:admin' | chpasswd \
 && sed -i -E 's/^(passwd|group):.*/\1: files winbind/' /etc/nsswitch.conf
COPY smb.conf /etc/samba/smb.conf
COPY krb5.conf /etc/krb5.conf
COPY start.sh /start.sh
RUN chmod +x /start.sh
ENTRYPOINT ["/start.sh"]
