# 5. No SwiftData relationships: records refer to each other by `uid`.

Status: In force. Area: Foundations: storage, sync and safety.

The task tracker found CloudKit's first download leaving relationship links unconnected (`parentUID` fix). Plain string IDs avoid that and match the web app's IDs, so migrated data keeps every ID. No unique constraints; every attribute has a default; typed text (note bodies, quotes, names) is `.allowsCloudEncryption`; drawings and source chapters are external-storage data.
