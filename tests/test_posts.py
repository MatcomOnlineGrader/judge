from django.test import TestCase
from django.urls import reverse

from api.models import Post
from mog.utils import secure_html
from tests import FixturedTestCase


class SecureHtmlTestCase(TestCase):
    def test_keeps_inline_markup_as_written(self):
        html = secure_html(
            "<p>Some text (<em>italic</em>), and <strong>bold</strong>.</p>"
        )
        self.assertIn(
            "<p>Some text (<em>italic</em>), and <strong>bold</strong>.</p>", html
        )

    def test_removes_scripts_and_forms(self):
        html = secure_html(
            '<p>a</p><script>alert(1)</script><form action="/x"><input></form>'
        )
        self.assertIn("<p>a</p>", html)
        self.assertNotIn("<script", html)
        self.assertNotIn("<form", html)

    def test_removes_event_attributes(self):
        html = secure_html(
            '<p onclick="alert(1)" class="x">a</p><img src="/a.png" onerror="alert(2)" OnLoad="alert(3)">'
        )
        self.assertNotIn("alert", html)
        self.assertIn('class="x"', html)
        self.assertIn('src="/a.png"', html)

    def test_empty(self):
        self.assertEqual(secure_html(""), "")
        self.assertIsNone(secure_html(None))


class PostDetailMetaTestCase(FixturedTestCase):
    def url(self, post):
        return reverse("mog:post", kwargs={"pk": post.pk, "slug": post.slug})

    def test_meta_description_uses_post_description(self):
        post = self.newPost(
            self.newUser("author"), meta_description="A short summary of the post"
        )
        response = self.client.get(self.url(post))
        self.assertRegex(
            response.content.decode(),
            r'<meta name="description"\s+content="A short summary of the post">',
        )
        self.assertContains(
            response,
            '<meta property="og:description" content="A short summary of the post" />',
        )

    def test_meta_description_falls_back_to_site_description(self):
        post = self.newPost(self.newUser("author"), meta_description="")
        response = self.client.get(self.url(post))
        self.assertContains(
            response,
            "Matcom Online Grader. Programming contests, algorithms and mathematics.",
        )
        self.assertNotContains(response, 'property="og:description"')

    def test_article_metas_use_https_and_valid_quotes(self):
        user = self.newUser("author")
        post = self.newPost(user)
        response = self.client.get(self.url(post))
        self.assertContains(
            response,
            '<meta property="og:url" content="https://matcomgrader.com%s" />'
            % self.url(post),
        )
        self.assertContains(
            response,
            '<meta property="article:author" content="https://matcomgrader.com%s" />'
            % reverse("mog:user", kwargs={"user_id": user.pk}),
        )
        self.assertNotContains(response, "http://matcomgrader.com")

    def test_og_image_uses_post_image(self):
        post = self.newPost(
            self.newUser("author"), meta_image="https://example.com/post.png"
        )
        response = self.client.get(self.url(post))
        self.assertContains(
            response,
            '<meta property="og:image" content="https://example.com/post.png" />',
        )

    def test_og_image_falls_back_to_site_logo(self):
        post = self.newPost(self.newUser("author"), meta_image="")
        response = self.client.get(self.url(post))
        self.assertContains(
            response,
            '<meta property="og:image" content="https://matcomgrader.com/static/mog/images/logo.png" />',
        )


class PostCreateTestCase(FixturedTestCase):
    def test_meta_image_is_optional(self):
        # An admin, so a BLOCK_PUBLIC_ACTIONS flag in settings.ini cannot interfere.
        self.login(self.newAdmin("author"))
        response = self.client.post(
            reverse("mog:post_create"),
            {"name": "A post", "body": "<p>Body</p>", "meta_description": "Summary"},
        )
        post = Post.objects.get(name="A post")
        self.assertRedirects(
            response,
            reverse("mog:post", kwargs={"pk": post.pk, "slug": post.slug}),
            fetch_redirect_response=False,
        )
        self.assertFalse(post.meta_image)
