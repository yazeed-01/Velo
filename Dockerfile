FROM hexpm/elixir:1.19.2-erlang-27.2-alpine-3.22.4 AS builder

RUN apk add --no-cache build-base git ca-certificates

WORKDIR /app

ENV MIX_ENV=prod

COPY mix.exs mix.lock* ./

RUN mix local.hex --force && mix local.rebar --force
RUN mix deps.get --only prod && mix deps.compile

COPY config ./config
COPY lib ./lib
COPY priv ./priv

RUN mix compile
RUN mix release

FROM alpine:3.22.4

RUN apk add --no-cache libstdc++ ncurses-libs ca-certificates openssl

WORKDIR /app

COPY --from=builder /app/_build/prod/rel/velo ./

EXPOSE 4000

ENV MIX_ENV=prod

CMD ["/app/bin/velo", "start"]