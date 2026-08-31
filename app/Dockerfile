FROM node:20-alpine

ENV NODE_ENV=production
WORKDIR /app

COPY package.json ./
RUN npm install --omit=dev && npm cache clean --force

COPY server.js loadgen.js ./
COPY public ./public

# Deliberately small heap so the leak scenario reaches OOM within demo time.
ENV NODE_OPTIONS="--max-old-space-size=192"
ENV PORT=8080
EXPOSE 8080

CMD ["node", "server.js"]
