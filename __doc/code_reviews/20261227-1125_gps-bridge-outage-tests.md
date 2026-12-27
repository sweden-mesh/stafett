# The GPS bridge when the hotspot drops out: a trial with the real service

`test/bridge/outage_run.dart` drives the app's own code against the real GPS service through a connection that the trial cuts. It is run by hand, since it
needs the service's code. The radio and the phone's GPS are stand-ins, the database, the requests and the service are the real ones.

## [QA Architect] What it does

A made-up drive with a reading every 2 seconds, three rounds of: open, connection refused, no answer at all, the answer lost after the service had stored,
cut in the middle of a request, a login page that says 200. In each round the service is killed and started just after answers were lost. Then an hour
without a network, with the app closed and started in the middle and a command waiting at the service.

Result: 2,580 readings, each stored once and in order. After the hour 2,025 waited, which took 0.3 s and 595 kB to hand over on this machine, 294 bytes a
reading. The command was run once.

## [Senior Test Engineer] Does it see a fault?

Six faults planted, all caught: the phone forgets a reading that was not taken, believes a login page, sends in the wrong order, forgets which command it ran;
the service forgets at a start what it had, and stores a repeat.

## [QA Architect] Verdict

Approved. Not part of it: how long Android takes to find the hotspot again, and Bluetooth beside it. That is tried on the Pixel 6 with the whole chain.
