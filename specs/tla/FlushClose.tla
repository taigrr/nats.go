---------------------------- MODULE FlushClose ----------------------------
(***************************************************************************)
(* Flush/FlushTimeout vs PONG processing, Close and reconnect in nats.go   *)
(* v1.56.0.                                                                *)
(* Models:                                                                 *)
(*   nats.go:6276-6314 FlushTimeout (sendPing, select ch/timer, close(ch)  *)
(*                     on success, removeFlushEntry on error)              *)
(*   nats.go:6226-6239 removeFlushEntry, 6242-6247 sendPing                *)
(*   nats.go:4412-4425 processPong (pop under lock, send outside it)       *)
(*   nats.go:6394-6402 clearPendingFlushCalls, called from close           *)
(*   (6439) and processOpErr on disconnect (3780-3805).                    *)
(* Abstractions: pongs is a sequence of flusher ids or "nil"; the server   *)
(* answers each PING sent on the current connection in order; a           *)
(* disconnect drops the in-flight PINGs and happens at most once; each     *)
(* flusher calls Flush once; the timer may fire at any time.              *)
(***************************************************************************)
EXTENDS Sequences, Naturals
CONSTANT Fl

VARIABLES fpc, pongs, inflight, buf, chClosed, pp, closed, disc, panicked
vars == <<fpc, pongs, inflight, buf, chClosed, pp, closed, disc, panicked>>

Init == /\ fpc = [f \in Fl |-> "idle"] /\ pongs = <<>> /\ inflight = 0
        /\ buf = [f \in Fl |-> 0] /\ chClosed = [f \in Fl |-> FALSE]
        /\ pp = "idle" /\ closed = FALSE /\ disc = FALSE /\ panicked = FALSE

CloseAll(S) == [f \in Fl |-> chClosed[f] \/ \E i \in 1..Len(S) : S[i] = f]

Start(f) == /\ fpc[f] = "idle"
            /\ IF closed THEN fpc' = [fpc EXCEPT ![f] = "done"]
                         /\ UNCHANGED <<pongs, inflight>>
               ELSE /\ pongs' = Append(pongs, f) /\ inflight' = inflight + 1
                    /\ fpc' = [fpc EXCEPT ![f] = "wait"]
            /\ UNCHANGED <<buf, chClosed, pp, closed, disc, panicked>>

Recv(f) == /\ fpc[f] = "wait" /\ (buf[f] = 1 \/ chClosed[f])
           /\ IF buf[f] = 1
                THEN /\ buf' = [buf EXCEPT ![f] = 0]
                     /\ panicked' = (panicked \/ chClosed[f])
                     /\ chClosed' = [chClosed EXCEPT ![f] = TRUE]
                     /\ pongs' = pongs
                ELSE /\ UNCHANGED <<buf, panicked, chClosed>>
                     /\ pongs' = [i \in 1..Len(pongs) |->
                                    IF pongs[i] = f THEN "nil" ELSE pongs[i]]
           /\ fpc' = [fpc EXCEPT ![f] = "done"]
           /\ UNCHANGED <<inflight, pp, closed, disc>>

Timeout(f) == /\ fpc[f] = "wait"
              /\ pongs' = [i \in 1..Len(pongs) |->
                             IF pongs[i] = f THEN "nil" ELSE pongs[i]]
              /\ fpc' = [fpc EXCEPT ![f] = "done"]
              /\ UNCHANGED <<inflight, buf, chClosed, pp, closed, disc, panicked>>

PongPop == /\ pp = "idle" /\ inflight > 0 /\ ~closed
           /\ inflight' = inflight - 1
           /\ IF pongs # <<>>
                THEN /\ pp' = Head(pongs) /\ pongs' = Tail(pongs)
                ELSE UNCHANGED <<pp, pongs>>
           /\ UNCHANGED <<fpc, buf, chClosed, closed, disc, panicked>>

PongSend == /\ pp \in Fl
            /\ IF chClosed[pp] THEN panicked' = TRUE /\ UNCHANGED buf
               ELSE /\ buf[pp] = 0
                    /\ buf' = [buf EXCEPT ![pp] = 1] /\ UNCHANGED panicked
            /\ pp' = "idle"
            /\ UNCHANGED <<fpc, pongs, inflight, chClosed, closed, disc>>

PongNil == pp = "nil" /\ pp' = "idle"
           /\ UNCHANGED <<fpc, pongs, inflight, buf, chClosed, closed, disc, panicked>>

Disconnect == /\ ~disc /\ ~closed
              /\ disc' = TRUE /\ inflight' = 0
              /\ chClosed' = CloseAll(pongs) /\ pongs' = <<>>
              /\ UNCHANGED <<fpc, buf, pp, closed, panicked>>

Close == /\ ~closed
         /\ closed' = TRUE /\ inflight' = 0
         /\ chClosed' = CloseAll(pongs) /\ pongs' = <<>>
         /\ UNCHANGED <<fpc, buf, pp, disc, panicked>>

Next == \/ \E f \in Fl : Start(f) \/ Recv(f) \/ Timeout(f)
        \/ PongPop \/ PongSend \/ PongNil \/ Disconnect \/ Close

Spec == Init /\ [][Next]_vars /\ WF_vars(PongSend) /\ WF_vars(PongNil)
        /\ \A f \in Fl : WF_vars(Timeout(f))

NoPanic == ~panicked
\* processPong never blocks forever on a flusher's channel.
PongNeverBlocks == pp \in Fl => buf[pp] = 0 \/ chClosed[pp]
FlushReturns == \A f \in Fl : fpc[f] = "wait" ~> fpc[f] = "done"
PongReturns == pp \in Fl ~> pp = "idle"
=============================================================================
