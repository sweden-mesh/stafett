# Stafett, messages wait in the radio until its groups are known: tests

Command: `scripts/test.sh`, whole suite: 2752 passed. Faults planted with the workspace's `planning/tools/break-check.py`. Coverage in percent: not
measured, every changed line has a planted fault instead.

[QA Architect] **Report 1.** Ten faults planted, eight caught. Missed: a start that was never released, and groups that the radio refuses to
give, where a later message was not tried.

[Senior Test Engineer] Both tests sharpened. The first needed the start's news to arrive before the next start, as on a phone.

[QA Architect] **Report 2.** 10 of 10 caught. Good paths: the first start, a later start, one who asks for the messages. Bad paths: the link
closes at each of the three first groups, the radio refuses the groups, a start that is cut off.

A reader who did not write the change cut the link at every frame of the start, connected another radio, and disconnected during the wait. One
fault: a single lost answer about the groups let the messages go too early. The groups are now read once more first. Accepted: when two
answers in a row are lost and the link then closes, a group's message can still be lost.

A test of the Advanced page counted every command to the radio, and now leaves out the fetching of messages, which comes a moment later than
before.
