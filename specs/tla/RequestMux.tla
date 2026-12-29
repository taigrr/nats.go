---------------------------- MODULE RequestMux ----------------------------
(***************************************************************************)
(* New-style Request response mux of nats.go v1.56.0.                      *)
(* Models:                                                                 *)
(*   nats.go:5003-5040 respHandler (grab+delete under nc.mu, then          *)
(*                     non-blocking send on the buffered chan)             *)
(*   nats.go:5043-5069 createNewRequestAndSend (register token, publish)   *)
(*   nats.go:5119-5147 newRequest (select on mch vs timer; delete on to)   *)
(*   nats.go:4885-4932 publish (error returns: closed, max payload,        *)
(*                     reconnect buffer exceeded)                          *)
(*   nats.go:6406-6413 clearPendingRequestCalls, 6419-6442 close           *)
(* Abstractions: one token per request, mch has capacity 1                 *)
(* (RequestChanLen), the respMux subscription always exists, the server    *)
(* sends at most one reply per published request and the reply may arrive *)
(* after the timeout. Publish errors other than closed are a              *)
(* nondeterministic choice enabled by PubErr. The len(respMap)==1 fallback  *)
(* for rewritten subjects is not modelled. Mutex sections are atomic steps.*)
(***************************************************************************)
EXTENDS Naturals
CONSTANTS Reqs, PubErr

VARIABLES pc, respMap, buf, chClosed, sent, replied, h, closed, panicked
vars == <<pc, respMap, buf, chClosed, sent, replied, h, closed, panicked>>

Init == /\ pc = [r \in Reqs |-> "idle"]
        /\ respMap = {}
        /\ buf = [r \in Reqs |-> 0]
        /\ chClosed = [r \in Reqs |-> FALSE]
        /\ sent = [r \in Reqs |-> FALSE]
        /\ replied = [r \in Reqs |-> FALSE]
        /\ h = "idle"
        /\ closed = FALSE
        /\ panicked = FALSE

\* createNewRequestAndSend: register under lock, no closed check (5044-5062)
Register(r) == /\ pc[r] = "idle"
               /\ respMap' = respMap \cup {r}
               /\ pc' = [pc EXCEPT ![r] = "reg"]
               /\ UNCHANGED <<buf, chClosed, sent, replied, h, closed, panicked>>

\* publish succeeds (5064)
PubOK(r) == /\ pc[r] = "reg" /\ ~closed
            /\ sent' = [sent EXCEPT ![r] = TRUE]
            /\ pc' = [pc EXCEPT ![r] = "wait"]
            /\ UNCHANGED <<respMap, buf, chClosed, replied, h, closed, panicked>>

\* publish returns an error; newRequest returns without touching respMap (5064-5066, 5121-5123)
PubFail(r) == /\ pc[r] = "reg" /\ (closed \/ PubErr)
              /\ pc' = [pc EXCEPT ![r] = "done"]
              /\ UNCHANGED <<respMap, buf, chClosed, sent, replied, h, closed, panicked>>

Recv(r) == /\ pc[r] = "wait" /\ (buf[r] = 1 \/ chClosed[r])
           /\ buf' = [buf EXCEPT ![r] = 0]
           /\ pc' = [pc EXCEPT ![r] = "done"]
           /\ UNCHANGED <<respMap, chClosed, sent, replied, h, closed, panicked>>

Timeout(r) == /\ pc[r] = "wait"
              /\ respMap' = respMap \ {r}
              /\ pc' = [pc EXCEPT ![r] = "done"]
              /\ UNCHANGED <<buf, chClosed, sent, replied, h, closed, panicked>>

\* respHandler first half under nc.mu (5004-5030)
Grab(r) == /\ h = "idle" /\ sent[r] /\ ~replied[r]
           /\ replied' = [replied EXCEPT ![r] = TRUE]
           /\ IF ~closed /\ r \in respMap
                 THEN /\ respMap' = respMap \ {r} /\ h' = r
                 ELSE /\ UNCHANGED respMap /\ h' = "idle"
           /\ UNCHANGED <<pc, buf, chClosed, sent, closed, panicked>>

\* respHandler non-blocking send (5035-5039)
Deliver == /\ h \in Reqs
           /\ IF chClosed[h] THEN panicked' = TRUE /\ UNCHANGED buf
              ELSE /\ buf' = [buf EXCEPT ![h] = 1] /\ UNCHANGED panicked
           /\ h' = "idle"
           /\ UNCHANGED <<pc, respMap, chClosed, sent, replied, closed>>

Close == /\ ~closed
         /\ closed' = TRUE
         /\ chClosed' = [r \in Reqs |-> chClosed[r] \/ r \in respMap]
         /\ respMap' = {}
         /\ UNCHANGED <<pc, buf, sent, replied, h, panicked>>

Next == \/ \E r \in Reqs : Register(r) \/ PubOK(r) \/ PubFail(r) \/ Recv(r)
                           \/ Timeout(r) \/ Grab(r)
        \/ Deliver \/ Close

Spec == Init /\ [][Next]_vars

TypeOK == /\ pc \in [Reqs -> {"idle", "reg", "wait", "done"}]
          /\ respMap \subseteq Reqs
          /\ h \in Reqs \cup {"idle"}

\* close(ch) racing with a send on it would panic the readLoop.
NoSendOnClosed == ~panicked
\* Every Request that has returned has removed its token from nc.respMap.
NoLeakedToken == \A r \in Reqs : pc[r] = "done" => r \notin respMap
\* After Close, nc.respMap holds nothing (clearPendingRequestCalls).
EmptyAfterClose == closed => respMap = {} \/ \E r \in Reqs : pc[r] = "reg"
=============================================================================
