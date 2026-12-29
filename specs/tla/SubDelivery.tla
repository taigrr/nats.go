---------------------------- MODULE SubDelivery ----------------------------
(***************************************************************************)
(* Async Subscription delivery goroutine vs Unsubscribe / Close in nats.go *)
(* v1.56.0.                                                                *)
(* Models:                                                                 *)
(*   nats.go:3926-4018 waitForMsgs (pop under s.mu, read s.closed, call    *)
(*                     mcb outside the lock, pDone on exit)                *)
(*   nats.go:4028-4280 processMsg (append to pending list, pCond.Signal)   *)
(*   nats.go:5444-5481 removeSub (s.closed=true, Broadcast)                *)
(*   nats.go:5758-5810 unsubscribe (removeSub when max==0, !drain)         *)
(*   nats.go:6460-6496 close (s.closed=true, Signal for async subs)        *)
(* Abstractions: one async subscription, at most MaxMsgs messages, no     *)
(* AutoUnsubscribe max, no barriers or JetStream. Drain is covered by its  *)
(* own polling goroutine checkDrained (5675-5730) and is abstracted as     *)
(* Unsubscribe once pMsgs==0.                                              *)
(***************************************************************************)
EXTENDS Naturals
CONSTANT MaxMsgs

VARIABLES pend, sent, sclosed, wpc, unsubRet, late, done
vars == <<pend, sent, sclosed, wpc, unsubRet, late, done>>

Init == /\ pend = 0 /\ sent = 0 /\ sclosed = FALSE /\ wpc = "loop"
        /\ unsubRet = FALSE /\ late = FALSE /\ done = 0

\* processMsg drops messages for a closed sub (sub.closed check under s.mu)
Arrive == /\ sent < MaxMsgs /\ ~sclosed
          /\ sent' = sent + 1 /\ pend' = pend + 1
          /\ UNCHANGED <<sclosed, wpc, unsubRet, late, done>>

Pop == /\ wpc = "loop" /\ (pend > 0 \/ sclosed)
       /\ pend' = IF pend > 0 THEN pend - 1 ELSE 0
       /\ wpc' = IF sclosed THEN "exit" ELSE "deliver"
       /\ UNCHANGED <<sent, sclosed, unsubRet, late, done>>

Deliver == /\ wpc = "deliver"
           /\ late' = (late \/ unsubRet)
           /\ wpc' = "loop"
           /\ UNCHANGED <<pend, sent, sclosed, unsubRet, done>>

Exit == /\ wpc = "exit"
        /\ done' = done + 1 /\ wpc' = "gone"
        /\ UNCHANGED <<pend, sent, sclosed, unsubRet, late>>

Unsubscribe == /\ ~unsubRet
               /\ sclosed' = TRUE /\ unsubRet' = TRUE
               /\ UNCHANGED <<pend, sent, wpc, late, done>>

ConnClose == /\ ~sclosed
             /\ sclosed' = TRUE
             /\ UNCHANGED <<pend, sent, wpc, unsubRet, late, done>>

Next == Arrive \/ Pop \/ Deliver \/ Exit \/ Unsubscribe \/ ConnClose
Spec == Init /\ [][Next]_vars /\ WF_vars(Pop) /\ WF_vars(Deliver) /\ WF_vars(Exit)

\* Unsubscribe doc: "interest in the subject is removed" -- a caller might
\* expect no callback after Unsubscribe returns. Holds only for messages
\* not yet popped; a popped message is still delivered.
NoDeliveryAfterUnsubscribe == ~late
\* The subscription closed handler (pDone) runs at most once.
DoneOnce == done <= 1
DeliveryExits == sclosed ~> wpc = "gone"
=============================================================================
