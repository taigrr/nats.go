# Concurrency coverage (nats.go v1.56.0)

- nats.go | RequestMux, AsyncCallbacks, FlushClose, SubDelivery (reconnect pending-buffer flush and readLoop/flusher restart not modelled)
- context.go | RequestMux (RequestWithContext uses the same respMap/mch path; ctx.Done replaces the timer)
- timer.go | none: sync.Pool of timers, no cross-goroutine protocol
- internal/syncx/map.go | none: typed wrapper over sync.Map
- enc.go | none: deprecated EncodedConn, wraps nats.go subscriptions
- js.go, jsm.go, kv.go, object.go | none: legacy JetStream, not used by Crush
- jetstream/*.go | none: JetStream API, not used by Crush
- micro/service.go, micro/conn_hooks.go | none: micro services framework, not used by Crush
- encoders/protobuf/testdata/pbtest.pb.go | none: generated
