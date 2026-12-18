FROM nginx:alpine
RUN apk add --no-cache socat
COPY print.sh /docker-entrypoint.d/10-print.sh
COPY index.html /usr/share/nginx/html/index.html
RUN chmod +x /docker-entrypoint.d/10-print.sh
