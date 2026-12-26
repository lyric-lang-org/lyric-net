# Building lyric-net

[1. Serve the second client](01-stalled-client.md) builds a nonblocking TCP
library and a framed echo server. To try an existing build from source, jump
to [Take it for a Spin](01-stalled-client.md#take-it-for-a-spin).

[2. Make the connection](02-make-the-connection.md) adds an outbound client.
[Run both Lyric programs together](02-make-the-connection.md#take-it-for-a-spin).

[3. Deadlines belong to operations](03-deadline.md) gives a short exchange one
budget and each send on a persistent connection its own.
[Try a slow reply](03-deadline.md#take-it-for-a-spin). The deadline is a local
value with no new stored relationships.

## Read the pictures

Follow the arrow from the holder. Heavy solid lines own; thin dashed lines
refer without owning. A hollow head means one slot, not necessarily occupied;
a filled head means many. For example, a fictional shelf could own many books
and point weakly to one current choice. Draw that as a heavy filled arrow and
a dashed hollow arrow. A hollow diamond at the tail marks a stored value.
Dotted arrows require the target to remain valid. The figure sources list each relationship once, not once per direction:
[six in Chapter 1](echo.dot), [one in Chapter 2](connect.dot).

## Build it yourself

Start in an isolated workspace with the chapter, figure, launcher, read-only
Python graders and toolchain. For each later chapter start with the accepted
preceding sources (the single-module Chapter 2 for Chapter 3). Exclude solutions
for the chapter under construction, experiments and private repair notes. Agents use spec-execution and Lyric coding guidance when available.
Read the current Lyric cheat sheet before coding. Ask about conflicting
requirements or missing tools rather than guessing or widening access.

Read the tests freely. Keep checks outside the implementation and in Python,
not Lyric or C. Don't edit them or their expected answers. Run all retained
checks through your chapter and any checks specific to it. Report commands,
results, assistance and anything blocked. Passing checks doesn't replace
explaining the design or a reader trying the walkthrough.
