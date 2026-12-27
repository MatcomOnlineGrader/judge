import html

from bs4 import BeautifulSoup
from django.utils.safestring import mark_safe


def get_special_day(date):
    """
    Given a date returns a string describing
    whether that day is special or not. Non
    special days are considered regulars.
    - Valentine Day (February, 14)
    - Halloween (October, 31)
    - Thanksgiving (Fourth Thursday of November)
    - Christmas (19 to 31 of December)
    """
    day = "regular"
    if date.month == 2 and date.day == 14:
        day = "valentine"
    if date.month == 10 and date.day == 31:
        day = "halloween"
    if date.month == 11 and 22 <= date.day <= 28 and date.weekday() == 3:
        day = "thanksgiving"
    if date.month == 12 and 19 <= date.day <= 31:
        day = "christmas"
    return day


def unescape(value):
    return mark_safe(html.unescape(value))


def secure_html(html):
    """
    Remove all scrips, forms & events on every tag in
    a chunk of HTML code
    """
    if not html:
        return html
    soup = BeautifulSoup(html, "html5lib")
    # Remove all scripts
    for tag in soup.find_all("script"):
        tag.extract()
    # Remove all forms
    for tag in soup.find_all("form"):
        tag.extract()
    # Remove all attributes starting with on-
    # to avoid js execution when events fired.
    for tag in soup.find_all():
        # Copy the keys: deleting while iterating the dict raises an error.
        for attr in list(tag.attrs):
            if attr and attr.lower().startswith("on"):
                del tag[attr]
    # str() keeps the markup as written. prettify() put line breaks inside
    # inline tags, which browsers show as spaces, as in "( <em>text</em> )".
    return str(soup)


def user_rating(user):
    """return user rating"""
    return user.profile.rating if hasattr(user, "profile") else 0
