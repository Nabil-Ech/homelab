#!/bin/sh
touch /usr/share/nginx/html/jobs.txt
socat -u TCP-LISTEN:9100,fork,reuseaddr OPEN:/usr/share/nginx/html/jobs.txt,append &
