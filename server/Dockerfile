FROM golang:1.22-alpine AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /nameh-push .

FROM gcr.io/distroless/static:nonroot
COPY --from=build /nameh-push /nameh-push
ENV DATA_DIR=/data LISTEN=:8787
VOLUME /data
EXPOSE 8787
ENTRYPOINT ["/nameh-push"]
