from django.db import IntegrityError, transaction
from django.db.models import Q
from django.core import signing
from django.shortcuts import get_object_or_404

from django_filters.rest_framework import DjangoFilterBackend

from rest_framework import filters, status, viewsets
from rest_framework.response import Response
from rest_framework.permissions import AllowAny
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.decorators import action, api_view, permission_classes

from .models import Event, Subscription
from .serializers import EmailSubscriptionSerializer, EventSerializer, NewEmailSubscriptionSerializer
from .permissions import (
    SYS_ADMIN,
    IsEventOwner,
    IsRegisteredUser,
    IsSystemAdminOrEventAdmin,
)

from . import notifications, scheduler
from core.firebase import init_firebase
from core.firebase_storage import delete_image, upload_image
from .tokens import read_unsubscribe_token


def _upload_event_image(image_file):
    """Sube la imagen de un evento a Firebase Storage y devuelve su URL."""
    init_firebase()  # Storage sigue usando Firebase; ya no lo inicializa la autenticación
    return upload_image(image_file, folder="events")


def _delete_event_image(image_url):
    """Elimina la imagen de un evento de Firebase Storage."""
    init_firebase()
    delete_image(image_url)


def _anonymous_subscription_exists(event, email):
    return Subscription.objects.filter(
        event=event, notification_email=email
    ).exists()


@api_view(["POST"])
@permission_classes([AllowAny])
def unsubscribe_via_token(request):
    token = request.data.get("token", "")

    try:
        data = read_unsubscribe_token(token)
    except signing.BadSignature:
        return Response(
            {"detail": "El enlace de desuscripción no es válido o está incompleto."},
            status=status.HTTP_400_BAD_REQUEST,
        )

    subscription = (
        Subscription.objects.select_related("event").filter(id=data.get("sid")).first()
    )

    if subscription is None:
        return Response(
            {
                "detail": "Esta suscripción ya había sido cancelada.",
                "event_name": None,
                "already": True,
            }
        )

    event_name = subscription.event.name
    subscription.delete()

    return Response(
        {
            "detail": "Te desuscribiste correctamente de este evento.",
            "event_name": event_name,
            "already": False,
        }
    )


class EventViewSet(viewsets.ModelViewSet):

    serializer_class = EventSerializer
    http_method_names = ["get", "post", "patch", "delete"]
    filter_backends = [
        DjangoFilterBackend,
        filters.SearchFilter,
        filters.OrderingFilter,
    ]
    filterset_fields = {
        "category": ["exact", "in"],
        "status": ["exact", "in"],
        "published": ["exact", "in"],
    }
    search_fields = ["name", "place"]
    ordering_fields = ["name", "datetime_start"]
    ordering = ["datetime_start"]

    def get_permissions(self):
        if self.action in ["list", "retrieve", "subscribe", "unsubscribe"]:
            return [AllowAny()]

        if self.action in ["create"]:
            return [IsRegisteredUser(), IsSystemAdminOrEventAdmin()]

        if self.action in ["partial_update", "publish", "destroy"]:
            return [IsRegisteredUser(), IsSystemAdminOrEventAdmin(), IsEventOwner()]

        return [IsRegisteredUser()]

    def get_queryset(self):
        queryset = Event.objects.all()
        user = self.request.user

        if not user.is_authenticated:
            return queryset.filter(published=True)

        # Publicados, más los propios (incluidos los borradores del organizador)
        return queryset.filter(Q(published=True) | Q(organizer_id=user.uid))

    def update(self, request, *args, **kwargs):
        """Serialize partial edits so each serializer reads the latest row state."""
        lookup_url_kwarg = self.lookup_url_kwarg or self.lookup_field
        with transaction.atomic():
            instance = get_object_or_404(
                self.filter_queryset(self.get_queryset()).select_for_update(),
                **{self.lookup_field: kwargs[lookup_url_kwarg]},
            )
            self.check_object_permissions(request, instance)
            return super().update(request, *args, **kwargs)

    def perform_create(self, serializer):
        image_file = self.request.FILES.get("image_file")
        image_url = _upload_event_image(image_file) if image_file else None
        user = self.request.user
        event = serializer.save(
            organizer_id=user.uid,
            organizer_email=user.email,
            image=image_url,
        )
        transaction.on_commit(lambda: scheduler.refresh_event(event.pk))

    def perform_update(self, serializer):
        event = self.get_object()
        if not event.is_editable():
            raise PermissionDenied(
                "No es posible modificar un evento publicado que este cancelado o finalizado."
            )

        previous = notifications.snapshot_event(event)

        image_file = self.request.FILES.get("image_file")
        if image_file:
            if event.image:
                _delete_event_image(event.image)
            image_url = _upload_event_image(image_file)
            updated_event = serializer.save(image=image_url)
        else:
            updated_event = serializer.save()
        transaction.on_commit(
            lambda: notifications.notify_event_update(previous, updated_event)
        )
        transaction.on_commit(lambda: scheduler.refresh_event(updated_event.pk))

    def perform_destroy(self, instance):
        is_system_admin = self.request.user.role == SYS_ADMIN

        if instance.published and not is_system_admin:
            raise PermissionDenied(
                "Solo el administrador del sistema puede eliminar eventos publicados."
            )

        if instance.image:
            _delete_event_image(instance.image)
        event_id = instance.id
        super().perform_destroy(instance)
        transaction.on_commit(lambda: scheduler.refresh_event(event_id))

    @action(detail=True, methods=["post"])
    def publish(self, request, pk=None):
        event = self.get_object()

        if event.published:
            raise ValidationError({"detail": "El evento ya esta publicado."})

        if event.status in ["CAN", "FIN"]:
            raise ValidationError(
                {"detail": ("No es posible publicar un evento cancelado o finalizado.")}
            )

        event.published = True
        event.save(update_fields=["published"])
        transaction.on_commit(lambda: scheduler.refresh_event(event.pk))
        serializer = self.get_serializer(event)

        return Response(serializer.data)

    @action(detail=True, methods=["post"], url_path="subscribe")
    def subscribe(self, request, pk=None):
        event = self.get_object()
        user = request.user

        if not event.published:
            raise ValidationError(
                {"detail": "Solo es posible suscribirse a eventos publicados."}
            )

        if event.status in ["CAN", "FIN"]:
            raise ValidationError(
                {
                    "detail": "No es posible suscribirse a un evento cancelado o finalizado."
                }
            )

        if user.is_authenticated:
            user_uid = user.uid
            if Subscription.objects.filter(event=event, user_id=user_uid).exists():
                raise ValidationError({"detail": "Ya estás suscrito a este evento."})

            try:
                with transaction.atomic():
                    subscription = Subscription.objects.create(
                        event=event,
                        user_id=user_uid,
                        notification_email=user.email or "",
                    )
            except IntegrityError:
                raise ValidationError(
                    {"detail": "Este usuario o correo ya está suscrito a este evento."}
                )
        else:
            serializer = NewEmailSubscriptionSerializer(data=request.data)
            serializer.is_valid(raise_exception=True)
            email = serializer.validated_data["email"]

            if _anonymous_subscription_exists(event, email):
                raise ValidationError(
                    {"detail": "Ese correo ya está suscrito a este evento."}
                )
            try:
                with transaction.atomic():
                    subscription = Subscription.objects.create(
                        event=event, notification_email=email
                    )
            except IntegrityError:
                if _anonymous_subscription_exists(event, email):
                    raise ValidationError(
                        {"detail": "Ese correo ya está suscrito a este evento."}
                    )
                raise

        transaction.on_commit(lambda: notifications.notify_subscribed(subscription))

        return Response(
            {"detail": "Suscripción realizada correctamente."},
            status=status.HTTP_201_CREATED,
        )

    @action(detail=True, methods=["post"], url_path="unsubscribe")
    def unsubscribe(self, request, pk=None):
        event = self.get_object()
        user = request.user

        if user.is_authenticated:
            user_uid = user.uid
            subscription = Subscription.objects.filter(
                event=event, user_id=user_uid
            ).first()
            if subscription is None:
                raise ValidationError({"detail": "No estás suscrito a este evento."})
        else:
            serializer = EmailSubscriptionSerializer(data=request.data)
            serializer.is_valid(raise_exception=True)
            email = serializer.validated_data["email"]
            subscription = Subscription.objects.filter(
                event=event, notification_email=email
            ).first()

            if subscription is None:
                raise ValidationError(
                    {"detail": "Ese correo no está suscrito a este evento."}
                )

        subscription.delete()
        return Response({"detail": "Suscripción cancelada correctamente."})
