class Problem(Exception):
    """A calendar could not be used. The message is written for the doctor.

    It must never contain a link, a token or anything from the calendar.
    """


class NotConnected(Problem):
    """The doctor has to sign in to the outside account again."""


class NotFound(Problem):
    """The calendar is not there."""


class Refused(Problem):
    """This one change was not accepted; others may still be."""
