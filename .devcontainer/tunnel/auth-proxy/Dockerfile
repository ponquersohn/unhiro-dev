FROM golang:1.26-alpine AS build
WORKDIR /src
COPY main.go .
RUN CGO_ENABLED=0 go build -trimpath -ldflags='-s -w' -o /gate main.go
FROM scratch
COPY --from=build /gate /gate
USER 65532:65532
ENTRYPOINT ["/gate"]
