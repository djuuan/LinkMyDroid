FROM oven/bun:1-alpine
WORKDIR /srv/relay
COPY package.json tsconfig.json ./
COPY src ./src
EXPOSE 8787
ENV HOST=0.0.0.0
ENV PORT=8787
CMD ["bun", "run", "src/index.ts"]
