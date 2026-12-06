# 2. Two app targets, like the task tracker.

Status: In force. Area: Foundations: storage, sync and safety.

`WordsOfLife` (iOS: iPhone and iPad, `TARGETED_DEVICE_FAMILY 1,2`) and `WordsOfLifeMac` (macOS, not sandboxed, so its folders stay in Application Support). Bundle ID `com.example.WordsOfLife`, team <your team ID>, deployment iOS 18 / macOS 14 as in the task tracker. Logic tests in `WordsOfLifeTests`, built straight from the files they cover (no app host).
