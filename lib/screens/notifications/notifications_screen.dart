import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timeago/timeago.dart' as timeago;
import '../feed/post_detail_screen.dart';
import '../../widgets/user_avatar.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _notifications = [];
  bool _isLoading = true;
  String _selectedFilter = 'All'; // 'All', 'Unread', 'Likes', 'Comments', 'Follows'
  Set<String> _followingIds = {};

  @override
  void initState() {
    super.initState();
    _fetchNotifications();
    _fetchFollowing();
  }

  Future<void> _fetchFollowing() async {
    final user = supabase.auth.currentUser;
    if (user == null) return;
    try {
      final result = await supabase
          .from('follows')
          .select('following_id')
          .eq('follower_id', user.id);
      if (mounted) {
        setState(() {
          _followingIds = Set<String>.from(
              (result as List).map((f) => f['following_id'].toString()));
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchNotifications() async {
    final user = supabase.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final response = await supabase
          .from('notifications')
          .select('''
            *,
            actor:profiles!notifications_actor_id_fkey(id, username, avatar_url),
            post:posts!notifications_post_id_fkey(id, content, image_url, author_id)
          ''')
          .eq('user_id', user.id)
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _notifications = List<Map<String, dynamic>>.from(response);
          _isLoading = false;
        });
      }
    } catch (e) {
      // Fallback query if foreign key join alias differs
      try {
        final response = await supabase
            .from('notifications')
            .select('''
              *,
              profiles(id, username, avatar_url)
            ''')
            .eq('user_id', user.id)
            .order('created_at', ascending: false);

        if (mounted) {
          setState(() {
            _notifications = List<Map<String, dynamic>>.from(response);
            _isLoading = false;
          });
        }
      } catch (err) {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  Future<void> _markAsRead(String notificationId) async {
    try {
      await supabase
          .from('notifications')
          .update({'is_read': true})
          .eq('id', notificationId);

      setState(() {
        final idx = _notifications.indexWhere((n) => n['id'].toString() == notificationId);
        if (idx != -1) {
          _notifications[idx]['is_read'] = true;
        }
      });
    } catch (_) {}
  }

  Future<void> _markAllAsRead() async {
    final user = supabase.auth.currentUser;
    if (user == null) return;

    try {
      await supabase
          .from('notifications')
          .update({'is_read': true})
          .eq('user_id', user.id)
          .eq('is_read', false);

      setState(() {
        for (var n in _notifications) {
          n['is_read'] = true;
        }
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('All notifications marked as read'),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to mark all as read: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _toggleFollow(String targetUserId) async {
    final user = supabase.auth.currentUser;
    if (user == null) return;

    final isFollowing = _followingIds.contains(targetUserId);

    setState(() {
      if (isFollowing) {
        _followingIds.remove(targetUserId);
      } else {
        _followingIds.add(targetUserId);
      }
    });

    try {
      if (isFollowing) {
        await supabase
            .from('follows')
            .delete()
            .eq('follower_id', user.id)
            .eq('following_id', targetUserId);
        await supabase.rpc('decrement_followers', params: {'user_id': targetUserId});
        await supabase.rpc('decrement_following', params: {'user_id': user.id});
      } else {
        await supabase.from('follows').insert({
          'follower_id': user.id,
          'following_id': targetUserId,
        });
        await supabase.rpc('increment_followers', params: {'user_id': targetUserId});
        await supabase.rpc('increment_following', params: {'user_id': user.id});
      }
    } catch (_) {
      // Revert on error
      setState(() {
        if (isFollowing) {
          _followingIds.add(targetUserId);
        } else {
          _followingIds.remove(targetUserId);
        }
      });
    }
  }

  List<Map<String, dynamic>> get _filteredNotifications {
    if (_selectedFilter == 'Unread') {
      return _notifications.where((n) => n['is_read'] == false).toList();
    } else if (_selectedFilter == 'Likes') {
      return _notifications.where((n) => n['type'] == 'like').toList();
    } else if (_selectedFilter == 'Comments') {
      return _notifications.where((n) => n['type'] == 'comment').toList();
    } else if (_selectedFilter == 'Follows') {
      return _notifications
          .where((n) => n['type'] == 'follow' || n['type'] == 'follow_request')
          .toList();
    }
    return _notifications;
  }

  void _onNotificationTap(Map<String, dynamic> notification) async {
    final notificationId = notification['id'].toString();
    if (notification['is_read'] != true) {
      _markAsRead(notificationId);
    }

    final post = notification['post'];
    final postId = notification['post_id'];

    if (postId != null) {
      if (post != null && post is Map<String, dynamic>) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PostDetailScreen(post: post),
          ),
        );
      } else {
        // Fetch post if nested post wasn't joined
        try {
          final res = await supabase
              .from('posts')
              .select('*, profiles(username, avatar_url)')
              .eq('id', postId)
              .maybeSingle();

          if (res != null && mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PostDetailScreen(post: res),
              ),
            );
          }
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = _notifications.where((n) => n['is_read'] == false).length;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        elevation: 0,
        title: Row(
          children: [
            const Text(
              'Notifications',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 20,
              ),
            ),
            if (unreadCount > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$unreadCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (unreadCount > 0)
            TextButton(
              onPressed: _markAllAsRead,
              child: const Text(
                'Mark all as read',
                style: TextStyle(color: Colors.blueAccent, fontSize: 13),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          // Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: ['All', 'Unread', 'Likes', 'Comments', 'Follows'].map((filter) {
                final isSelected = _selectedFilter == filter;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(filter),
                    selected: isSelected,
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _selectedFilter = filter);
                      }
                    },
                    selectedColor: Colors.white,
                    backgroundColor: const Color(0xFF1A1A1A),
                    labelStyle: TextStyle(
                      color: isSelected ? Colors.black : Colors.grey,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    side: BorderSide.none,
                  ),
                );
              }).toList(),
            ),
          ),
          const Divider(color: Color(0xFF222222), height: 1),

          // Main List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredNotifications.isEmpty
                    ? _buildEmptyState()
                    : RefreshIndicator(
                        onRefresh: _fetchNotifications,
                        child: ListView.separated(
                          itemCount: _filteredNotifications.length,
                          separatorBuilder: (_, __) => const Divider(
                            color: Color(0xFF1A1A1A),
                            height: 1,
                          ),
                          itemBuilder: (context, index) {
                            final notification = _filteredNotifications[index];
                            return _buildNotificationItem(notification);
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            _selectedFilter == 'Unread'
                ? Icons.mark_email_read_outlined
                : Icons.notifications_none,
            size: 64,
            color: Colors.grey[700],
          ),
          const SizedBox(height: 16),
          Text(
            _selectedFilter == 'Unread'
                ? 'No unread notifications'
                : 'No notifications yet',
            style: const TextStyle(
              color: Colors.grey,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'When people like, comment or follow you,\nyou will see them here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationItem(Map<String, dynamic> notification) {
    final isRead = notification['is_read'] == true;
    final type = notification['type'] ?? 'notification';
    final createdAt = notification['created_at'] != null
        ? DateTime.parse(notification['created_at'])
        : DateTime.now();

    final actor = notification['actor'] ?? notification['profiles'];
    final actorUsername = actor?['username'] ?? 'Someone';
    final actorAvatar = actor?['avatar_url'];
    final actorId = actor?['id']?.toString() ?? notification['actor_id']?.toString();

    IconData typeIcon;
    Color iconColor;
    String actionText;

    switch (type) {
      case 'like':
        typeIcon = Icons.favorite;
        iconColor = Colors.red;
        actionText = 'liked your post';
        break;
      case 'comment':
        typeIcon = Icons.chat_bubble;
        iconColor = Colors.blue;
        actionText = 'commented on your post';
        break;
      case 'follow':
        typeIcon = Icons.person_add;
        iconColor = Colors.green;
        actionText = 'started following you';
        break;
      case 'follow_request':
        typeIcon = Icons.person_add_outlined;
        iconColor = Colors.orange;
        actionText = 'sent you a follow request';
        break;
      case 'message':
        typeIcon = Icons.mail;
        iconColor = Colors.purple;
        actionText = 'sent you a message';
        break;
      default:
        typeIcon = Icons.notifications;
        iconColor = Colors.grey;
        actionText = 'interacted with you';
    }

    final isFollowingActor = actorId != null && _followingIds.contains(actorId);

    return InkWell(
      onTap: () => _onNotificationTap(notification),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        color: isRead ? Colors.transparent : const Color(0xFF141414),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Unread indicator dot
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isRead ? Colors.transparent : Colors.blueAccent,
              ),
            ),

            // Avatar with Type Badge overlay
            Stack(
              children: [
                UserAvatar(
                  avatarUrl: actorAvatar,
                  username: actorUsername,
                  radius: 22,
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      color: Color(0xFF0A0A0A),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      typeIcon,
                      size: 14,
                      color: iconColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),

            // Notification text content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      children: [
                        TextSpan(
                          text: actorUsername,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextSpan(text: ' $actionText.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    timeago.format(createdAt),
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),

            // Trailing Action Widget (Follow Back button or Post snippet indicator)
            if (type == 'follow' || type == 'follow_request') ...[
              if (actorId != null && actorId != supabase.auth.currentUser?.id)
                ElevatedButton(
                  onPressed: () => _toggleFollow(actorId),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isFollowingActor ? const Color(0xFF222222) : Colors.white,
                    foregroundColor: isFollowingActor ? Colors.white : Colors.black,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: const Size(60, 32),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: isFollowingActor
                          ? const BorderSide(color: Colors.grey)
                          : BorderSide.none,
                    ),
                  ),
                  child: Text(
                    isFollowingActor ? 'Following' : 'Follow',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
            ] else if (notification['post'] != null && notification['post']['image_url'] != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.network(
                  notification['post']['image_url'],
                  width: 40,
                  height: 40,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
