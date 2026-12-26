from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver

from care.models import Provider, ProviderPhoto, Review
from connections.models import Connection


class GoogleClinic(models.Model):
    """The clinic on Google that a doctor imports from. Goes when the connection goes.

    Google allows keeping what it sends for 30 days, so all of it is asked again every
    day and deleted when that fails for too long. See importing.py.
    """

    provider = models.OneToOneField(
        Provider, on_delete=models.CASCADE, related_name="google_clinic"
    )
    connection = models.OneToOneField(Connection, on_delete=models.CASCADE)
    # accounts/<number>/locations/<number>
    location = models.CharField(max_length=200)
    name = models.CharField(max_length=300)
    # Google's own figures. Its rules forbid mixing them with DocMe's.
    review_count = models.PositiveIntegerField(default=0)
    average_rating = models.FloatField(null=True)
    imported_at = models.DateTimeField()
    # When Google was last asked, whether it answered or not.
    checked_at = models.DateTimeField()
    # In plain words, for the doctor.
    problem = models.CharField(max_length=200, blank=True)

    def __str__(self):
        return f"Google clinic of {self.provider}"

    def delete_content(self):
        """Reviews and photos from Google. What the doctor's profile took over stays."""
        Review.objects.filter(
            provider_id=self.provider_id, source=Review.Source.GOOGLE
        ).delete()
        ProviderPhoto.objects.filter(
            provider_id=self.provider_id, source=ProviderPhoto.Source.GOOGLE
        ).delete()


@receiver(post_delete, sender=GoogleClinic)
def _clinic_deleted(sender, instance, **kwargs):
    instance.delete_content()
