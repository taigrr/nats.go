-------------------------- MODULE AsyncCallbacks --------------------------
(***************************************************************************)
(* Async callback dispatcher (ClosedHandler, DisconnectErrHandler,         *)
(* ErrorHandler) of nats.go v1.56.0.                                       *)
(* Models:                                                                 *)
(*   nats.go:3813-3871 asyncCBDispatcher / push / close / pushOrClose      *)
(*   nats.go:6498-6517 close(): push DisconnectedErrCB, ClosedCB, then the *)
(*                     nil sentinel, all under nc.mu                       *)
(*   nats.go:3488-3511 doReconnect pushing DisconnectedErrCB               *)
(*   Unguarded ErrorHandler pushes that only take nc.mu and never check    *)
(*   nc.isClosed(): nats.go:4268-4274 (slow consumer, readLoop),           *)
(*   4305-4330 processTransientError, 5714-5720 checkDrained,              *)
(*   6591-6597 Drain pushErr.                                              *)
(*   Guarded variant (Guarded=TRUE) mirrors flusher 4376-4390, which       *)
(*   checks isConnected under the same lock.                               *)
(* Abstractions: callbacks are tokens; the cond var is the "queue nonempty"*)
(* guard of Pop; each producer fires at most once.                         *)
(***************************************************************************)
EXTENDS Sequences, Naturals
CONSTANT Guarded

VARIABLES q, closed, reconn, errDone, dispExit, ran
vars == <<q, closed, reconn, errDone, dispExit, ran>>

Init == /\ q = <<>> /\ closed = FALSE /\ reconn = FALSE /\ errDone = FALSE
        /\ dispExit = FALSE /\ ran = <<>>

Disconnect == /\ ~reconn /\ ~closed
              /\ reconn' = TRUE
              /\ q' = Append(q, "disc")
              /\ UNCHANGED <<closed, errDone, dispExit, ran>>

\* close(CLOSED, true, nil); conn is non-nil only if not reconnecting
Close == /\ ~closed
         /\ closed' = TRUE
         /\ q' = q \o (IF reconn THEN <<"closed", "nil">>
                                 ELSE <<"disc", "closed", "nil">>)
         /\ UNCHANGED <<reconn, errDone, dispExit, ran>>

PushErr == /\ ~errDone
           /\ errDone' = TRUE
           /\ q' = IF Guarded /\ closed THEN q ELSE Append(q, "err")
           /\ UNCHANGED <<closed, reconn, dispExit, ran>>

Pop == /\ ~dispExit /\ q # <<>>
       /\ q' = Tail(q)
       /\ IF Head(q) = "nil" THEN dispExit' = TRUE /\ UNCHANGED ran
          ELSE ran' = Append(ran, Head(q)) /\ UNCHANGED dispExit
       /\ UNCHANGED <<closed, reconn, errDone>>

Next == Disconnect \/ Close \/ PushErr \/ Pop
Spec == Init /\ [][Next]_vars /\ WF_vars(Pop)

\* "notify the asyncCB handler that it can exit once all async callbacks
\* have been dispatched" (6513-6516): nothing is left behind the sentinel.
NoCallbackLost == dispExit => q = <<>>
\* ClosedHandler is the last callback that runs.
ClosedIsLast == \A i \in 1..Len(ran) : ran[i] = "closed" => i = Len(ran)
\* A Disconnect callback precedes the Closed callback.
DiscBeforeClosed == \A i \in 1..Len(ran) : ran[i] = "closed" =>
                       \E j \in 1..(i-1) : ran[j] = "disc"
=============================================================================
