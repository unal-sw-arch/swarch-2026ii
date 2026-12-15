from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from users.models import User


class Command(BaseCommand):
    help = "Cambia interactivamente el rol de una cuenta real para probar el sistema local."

    role_options = (
        ("1", User.Role.COMMUNITY),
        ("2", User.Role.EVENT_ADMIN),
        ("3", User.Role.IMPLEMENT_ADMIN),
        ("4", User.Role.SYS_ADMIN),
    )

    def handle(self, *args, **options):
        self._require_local_compose_database()

        self.stdout.write(self.style.WARNING(
            "Herramienta local para probar roles. Cambia permisos en la base; "
            "no la ejecutes contra un entorno compartido."
        ))
        if self._prompt("Escribe LOCAL para continuar: ") != "LOCAL":
            self.stdout.write("Cancelado; no se hicieron cambios.")
            return

        email = self._prompt("Correo UNAL del usuario: ").lower()
        if not email.endswith("@unal.edu.co"):
            raise CommandError("El correo debe pertenecer al dominio @unal.edu.co.")

        try:
            user = User.objects.get(email__iexact=email)
        except User.DoesNotExist as exc:
            raise CommandError(
                "No existe ese usuario. Primero inicia sesión con Google en la app "
                "para que Firebase lo registre en Users."
            ) from exc
        except User.MultipleObjectsReturned as exc:
            raise CommandError(
                "Hay más de un usuario con ese correo; no se cambió ningún rol."
            ) from exc

        firebase_uid = (user.firebase_uid or "").strip()
        if not firebase_uid:
            raise CommandError(
                "El usuario no tiene un UID de Firebase. Inicia sesión con Google "
                "a través del Gateway y vuelve a intentarlo."
            )
        if self._is_mock_uid(firebase_uid):
            raise CommandError(
                "La cuenta tiene un UID de prueba y no se puede usar aquí. "
                "Inicia sesión con una cuenta real de Google."
            )
        if not user.is_active or user.status != User.Status.ACTIVE:
            raise CommandError(
                "La cuenta está inactiva o sancionada. No se cambió su rol ni su estado."
            )

        current_role = self._role_label(user.role)
        self.stdout.write(
            f"\nCuenta: {user.email}\n"
            f"Firebase UID: {firebase_uid}\n"
            f"Rol actual: {current_role}\n"
            f"Facultad actual: {user.faculty or 'ninguna'}\n"
        )
        self.stdout.write("Roles disponibles:")
        for number, role in self.role_options:
            self.stdout.write(f"  {number}. {role} — {self._role_label(role)}")

        role_input = self._prompt("Elige un número o código de rol: ").upper()
        target_role = self._resolve_role(role_input)
        if target_role is None:
            raise CommandError("Opción de rol inválida; no se hicieron cambios.")

        target_faculty = None
        if target_role == User.Role.IMPLEMENT_ADMIN:
            self.stdout.write("Facultades disponibles:")
            for code, label in User.Faculty.choices:
                self.stdout.write(f"  {code} — {label}")
            faculty_input = self._prompt("Código de facultad: ").upper()
            faculty_codes = {code for code, _label in User.Faculty.choices}
            if faculty_input not in faculty_codes:
                raise CommandError(
                    "Código de facultad inválido; no se hicieron cambios."
                )
            target_faculty = faculty_input

        self.stdout.write(
            f"\nNuevo rol: {target_role} — {self._role_label(target_role)}\n"
            f"Nueva facultad: {target_faculty or 'ninguna'}\n"
        )
        expected_confirmation = f"CAMBIAR {user.email} A {target_role}"
        confirmation = self._prompt(
            f"Para confirmar, escribe exactamente «{expected_confirmation}»: "
        )
        if confirmation != expected_confirmation:
            self.stdout.write("Cancelado; no se hicieron cambios.")
            return

        with transaction.atomic():
            try:
                locked_user = User.objects.select_for_update().get(pk=user.pk)
            except User.DoesNotExist as exc:
                raise CommandError(
                    "El usuario dejó de existir; no se hicieron cambios."
                ) from exc

            if (
                locked_user.firebase_uid != firebase_uid
                or locked_user.role != user.role
                or locked_user.faculty != user.faculty
            ):
                raise CommandError(
                    "El usuario cambió durante la confirmación. Vuelve a ejecutar "
                    "el comando para revisar su estado actual."
                )

            locked_user.role = target_role
            locked_user.faculty = target_faculty
            locked_user.save(update_fields=["role", "faculty"])

        self.stdout.write(self.style.SUCCESS(
            f"Rol actualizado para {user.email}: {target_role}."
        ))
        self.stdout.write(
            "El Gateway conserva el perfil en caché hasta 60 segundos. "
            "Espera un minuto y recarga la app, o ejecuta `docker compose restart gateway` "
            "desde la raíz del proyecto para aplicar el cambio de inmediato."
        )

    @staticmethod
    def _require_local_compose_database():
        database = settings.DATABASES["default"]
        if (
            database.get("HOST") != "db"
            or database.get("NAME") != "undesparche_users"
        ):
            raise CommandError(
                "El comando solo funciona con la base local de Docker Compose "
                "(DB_HOST=db y DB_NAME=undesparche_users)."
            )

    @staticmethod
    def _is_mock_uid(firebase_uid):
        uid = firebase_uid.lower()
        return uid == "admin-uid" or uid.startswith(("mock_", "demo_user_", "test_uid_"))

    @staticmethod
    def _role_label(role):
        return dict(User.Role.choices).get(role, role)

    @classmethod
    def _resolve_role(cls, value):
        for number, role in cls.role_options:
            if value in {number, role}:
                return role
        return None

    @staticmethod
    def _prompt(message):
        try:
            return input(message).strip()
        except EOFError as exc:
            raise CommandError(
                "Se necesita una terminal interactiva; ejecuta `docker compose exec "
                "users python manage.py set_test_role` sin `-T`."
            ) from exc
