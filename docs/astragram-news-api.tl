// Restored from Telegram iOS dc23afea; getForYou query extension matches the retained client.
updateReadFeed#74585fb1 flags:# filter_id:int max_position:FeedPosition unread_count:flags.0?int unread_muted_count:flags.0?int = Update;
feedPosition#5059dc73 date:int peer:Peer id:int = FeedPosition;
feed.feedMessagesNotModified#db1a3503 = feed.FeedMessages;
feed.feedMessages#dcf754b9 flags:# max_position:flags.0?FeedPosition min_position:flags.1?FeedPosition read_max_position:flags.2?FeedPosition messages:Vector<Message> chats:Vector<Chat> users:Vector<User> = feed.FeedMessages;
feedItemMessage#7e73b3a5 message:Message = FeedItem;
feedItemMessageGroup#652f4c71 messages:Vector<Message> = FeedItem;
feedItemInterestCategories#6be7187b = FeedItem;
feed.forYouFeed#52577805 flags:# items:Vector<FeedItem> chats:Vector<Chat> users:Vector<User> = feed.ForYouFeed;
feed.interestCategory#6c4666e3 flags:# id:int title:string emoji:flags.0?string emoji_document_id:flags.1?long = feed.InterestCategory;
feed.interestCategoriesNotModified#79cf2195 = feed.InterestCategories;
feed.interestCategories#ecb62fa0 categories:Vector<feed.InterestCategory> selected:Vector<int> = feed.InterestCategories;
---functions---
channels.editChannelNews#d704f985 channel:InputChannel news:Bool = Updates;
feed.getFeed#7e76d7d3 flags:# offset_to_max_read:flags.3?true filter_id:int offset_position:flags.0?FeedPosition add_offset:int limit:int max_position:flags.1?FeedPosition min_position:flags.2?FeedPosition hash:long = feed.FeedMessages;
feed.readFeed#b436c1ff filter_id:int max_position:FeedPosition = Updates;
feed.getForYou#33b8e5eb flags:# query:flags.0?string limit:int = feed.ForYouFeed;
feed.getInterestCategories#ba7a1dba hash:long = feed.InterestCategories;
feed.setInterestCategories#9f2958dc category_ids:Vector<int> = Bool;
