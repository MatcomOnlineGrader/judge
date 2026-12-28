from unittest.mock import patch

from django.core import mail
from django.urls import reverse

from api.models import Message, UserFeedback
from tests import FixturedTestCase


class SendMessageTestCase(FixturedTestCase):
    def setUp(self):
        super().setUp()
        # Ensure a local BLOCK_PUBLIC_ACTIONS=true in settings.ini cannot mask
        # the permission checks exercised here.
        patcher = patch("mog.decorators.public_actions_blocked", return_value=False)
        patcher.start()
        self.addCleanup(patcher.stop)

    def send_url(self, target):
        return reverse("mog:send_message", kwargs={"user_id": target.pk})

    def test_cannot_send_message_without_accepted_problem(self):
        sender = self.newLoggedUser("sender")
        target = self.newUser("target")

        response = self.client.post(
            self.send_url(target),
            {"subject": "Hello", "body": "Spam message"},
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(Message.objects.count(), 0)
        self.assertEqual(len(mail.outbox), 0)
        self.assertEqual(sender.profile.points, 0)

    def test_can_send_message_with_accepted_problem(self):
        sender = self.newLoggedUser("sender")
        self.updateUserProfile(sender, points=5)
        target = self.newUser("target")

        response = self.client.post(
            self.send_url(target),
            {"subject": "Hello", "body": "Legit message"},
        )

        self.assertRedirects(
            response,
            reverse("mog:user", kwargs={"user_id": target.pk}),
            fetch_redirect_response=False,
        )
        self.assertEqual(Message.objects.count(), 1)
        message = Message.objects.get()
        self.assertEqual(message.source, sender)
        self.assertEqual(message.target, target)
        self.assertEqual(message.subject, "Hello")
        self.assertEqual(message.body, "Legit message")
        self.assertEqual(len(mail.outbox), 1)

    def test_cannot_send_message_to_self(self):
        user = self.newLoggedUser("sender")
        self.updateUserProfile(user, points=5)

        response = self.client.post(
            self.send_url(user),
            {"subject": "Note", "body": "To myself"},
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(Message.objects.count(), 0)
        self.assertEqual(len(mail.outbox), 0)

    def test_send_message_requires_login(self):
        target = self.newUser("target")

        response = self.client.post(
            self.send_url(target),
            {"subject": "Hello", "body": "Anonymous"},
        )

        self.assertEqual(response.status_code, 302)
        self.assertEqual(Message.objects.count(), 0)
        self.assertEqual(len(mail.outbox), 0)

    def test_profile_shows_alert_instead_of_send_button_without_accepted_problem(self):
        self.newLoggedUser("viewer")
        target = self.newUser("target")

        response = self.client.get(reverse("mog:user", kwargs={"user_id": target.pk}))

        self.assertEqual(response.status_code, 200)
        self.assertContains(
            response,
            "You need to accept some problem to be able to send messages.",
        )
        self.assertNotContains(response, 'data-target="#send-message"')
        self.assertNotContains(response, 'id="send-message"')

    def test_profile_shows_send_button_with_accepted_problem(self):
        viewer = self.newLoggedUser("viewer")
        self.updateUserProfile(viewer, points=5)
        target = self.newUser("target")

        response = self.client.get(reverse("mog:user", kwargs={"user_id": target.pk}))

        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'data-target="#send-message"')
        self.assertContains(response, 'id="send-message"')
        self.assertNotContains(
            response,
            "You need to accept some problem to be able to send messages.",
        )

    def test_own_profile_does_not_show_send_button_or_alert(self):
        user = self.newLoggedUser("viewer")

        response = self.client.get(reverse("mog:user", kwargs={"user_id": user.pk}))

        self.assertEqual(response.status_code, 200)
        self.assertNotContains(response, 'data-target="#send-message"')
        self.assertNotContains(
            response,
            "You need to accept some problem to be able to send messages.",
        )

    def test_anonymous_profile_does_not_show_send_button_or_alert(self):
        target = self.newUser("target")

        response = self.client.get(reverse("mog:user", kwargs={"user_id": target.pk}))

        self.assertEqual(response.status_code, 200)
        self.assertNotContains(response, 'data-target="#send-message"')
        self.assertNotContains(
            response,
            "You need to accept some problem to be able to send messages.",
        )

    def test_inbox_hides_reply_button_without_accepted_problem(self):
        sender = self.newUser("sender")
        self.updateUserProfile(sender, points=5)
        recipient = self.newLoggedUser("recipient")
        Message.objects.create(
            source=sender,
            target=recipient,
            subject="Welcome",
            body="Glad to have you here!",
        )

        response = self.client.get(
            reverse("mog:user_messages", kwargs={"user_id": recipient.pk})
        )

        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "Welcome")
        self.assertContains(response, "Glad to have you here!")
        self.assertContains(
            response,
            "You need to accept some problem to be able to send messages.",
        )
        self.assertNotContains(response, 'data-target="#send-message"')

    def test_inbox_shows_reply_button_with_accepted_problem(self):
        sender = self.newUser("sender")
        self.updateUserProfile(sender, points=5)
        recipient = self.newLoggedUser("recipient")
        self.updateUserProfile(recipient, points=5)
        Message.objects.create(
            source=sender,
            target=recipient,
            subject="Welcome",
            body="Glad to have you here!",
        )

        response = self.client.get(
            reverse("mog:user_messages", kwargs={"user_id": recipient.pk})
        )

        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'data-target="#send-message"')
        self.assertNotContains(
            response,
            "You need to accept some problem to be able to send messages.",
        )

    def test_feedback_hides_send_message_without_accepted_problem(self):
        reporter = self.newUser("reporter")
        admin = self.newAdmin("admin")
        self.login(admin)
        feedback = UserFeedback.objects.create(
            sender=reporter, subject="Bug", description="Details"
        )

        response = self.client.get(
            reverse("mog:feedback_view", kwargs={"feedback_id": feedback.pk})
        )

        self.assertEqual(response.status_code, 200)
        self.assertNotContains(response, 'data-target="#send-message"')

    def test_feedback_shows_send_message_with_accepted_problem(self):
        reporter = self.newUser("reporter")
        admin = self.newAdmin("admin")
        self.updateUserProfile(admin, points=5)
        self.login(admin)
        feedback = UserFeedback.objects.create(
            sender=reporter, subject="Bug", description="Details"
        )

        response = self.client.get(
            reverse("mog:feedback_view", kwargs={"feedback_id": feedback.pk})
        )

        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'data-target="#send-message"')
