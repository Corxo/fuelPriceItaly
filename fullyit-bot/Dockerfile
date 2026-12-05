FROM node:22-alpine

RUN apk update \
   && apk upgrade \
   && apk --no-cache add dcron libcap tzdata openrc

RUN cp /usr/share/zoneinfo/Europe/Rome /etc/localtime

# Build context = repo root (monorepo, npm workspaces)
COPY package.json /data/
COPY fullyit-bot/package.json fullyit-bot/tsconfig.json /data/fullyit-bot/
COPY fullyit-bot/src /data/fullyit-bot/src
COPY fullyit-bot/.env /data/fullyit-bot/

WORKDIR /data
RUN npm install --force --workspace fullyit-bot --include-workspace-root=false
RUN npm run build:bot

CMD /usr/sbin/crond && node /data/fullyit-bot/dist/main.js
