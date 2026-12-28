from django.contrib.auth.models import AnonymousUser

from . import FixturedTestCase
from mog.templatetags import security


class SecurityFilterTestCase(FixturedTestCase):
    def test_can_comment_on_post(self):
        post = self.newPost(self.newUser(username="author"))
        # inactive users cannot comment on post
        user = self.newUser(username="user1", is_active=False)
        self.assertFalse(security.can_comment_on_post(user, post))
        # users with 0 score cannot comment on post
        user = self.newUser(username="user2")
        self.assertFalse(security.can_comment_on_post(user, post))
        # active users with positive score can comment on post
        user = self.newUser(username="user3")
        self.updateUserProfile(user, points=5)
        self.assertTrue(security.can_comment_on_post(user, post))

    def test_can_send_message_to(self):
        target = self.newUser(username="target")
        # anonymous users cannot send messages
        self.assertFalse(security.can_send_message_to(AnonymousUser(), target))
        # inactive users cannot send messages even with positive score
        user = self.newUser(username="user1", is_active=False)
        self.updateUserProfile(user, points=5)
        self.assertFalse(security.can_send_message_to(user, target))
        # users with 0 score cannot send messages
        user = self.newUser(username="user2")
        self.assertFalse(security.can_send_message_to(user, target))
        # active users with positive score cannot send messages to themselves
        user = self.newUser(username="user3")
        self.updateUserProfile(user, points=5)
        self.assertFalse(security.can_send_message_to(user, user))
        # active users with positive score can send messages to another user
        self.assertTrue(security.can_send_message_to(user, target))
