package com.kanasta.accounts;

import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;
import java.util.Map;

// Business logic of the Accounts Service.
// AccountController stays thin and delegates here.
@Service
public class UserService {

    private final UserRepository users;
    private final BCryptPasswordEncoder encoder;
    private final NotificationPublisher notifications;

    public UserService(UserRepository users, BCryptPasswordEncoder encoder, NotificationPublisher notifications) {
        this.users = users;
        this.encoder = encoder;
        this.notifications = notifications;
    }

    public record SessionResult(String token, User user) {}

    public SessionResult register(String name, String email, String password, String phone, String address) {
        String cleanEmail = clean(email).toLowerCase();
        if (clean(name).isEmpty() || !cleanEmail.contains("@")) {
            throw error(HttpStatus.BAD_REQUEST, "Escribe tu nombre y un correo válido");
        }
        checkPassword(password);
        if (users.findByEmail(cleanEmail) != null) {
            throw error(HttpStatus.CONFLICT, "Ya existe una cuenta con ese correo");
        }

        User user = users.create(clean(name), cleanEmail, encoder.encode(password),
                clean(phone), clean(address), "CUSTOMER");
        notifications.publish("ACCOUNT_CREATED", user);
        return new SessionResult(users.createSession(user.id()), user);
    }

    public SessionResult login(String email, String password) {
        User user = users.findByEmail(clean(email).toLowerCase());
        if (user == null || password == null || !encoder.matches(password, user.passwordHash())) {
            throw error(HttpStatus.UNAUTHORIZED, "Correo o contraseña incorrectos");
        }
        if (!user.active()) {
            throw error(HttpStatus.FORBIDDEN, "Esta cuenta está desactivada. Comunícate con la tienda");
        }
        return new SessionResult(users.createSession(user.id()), user);
    }

    public void logout(String auth) {
        if (auth != null) {
            users.deleteSession(auth.replace("Bearer ", ""));
        }
    }

    public User session(String auth) {
        User user = auth == null ? null : users.findByToken(auth.replace("Bearer ", ""));
        if (user == null || !user.active()) {
            throw error(HttpStatus.UNAUTHORIZED, "La sesión no es válida");
        }
        return user;
    }

    public User me(Integer userId) {
        return currentUser(userId);
    }

    public User updateProfile(Integer userId, String name, String phone, String address) {
        User user = currentUser(userId);
        if (clean(name).isEmpty()) {
            throw error(HttpStatus.BAD_REQUEST, "El nombre no puede quedar vacío");
        }
        users.updateProfile(user.id(), clean(name), clean(phone), clean(address));
        return users.findById(user.id());
    }

    public Map<String, Boolean> changePassword(Integer userId, String currentPassword, String newPassword) {
        User user = currentUser(userId);
        if (currentPassword == null || !encoder.matches(currentPassword, user.passwordHash())) {
            throw error(HttpStatus.BAD_REQUEST, "La contraseña actual no es correcta");
        }
        checkPassword(newPassword);
        users.updatePassword(user.id(), encoder.encode(newPassword));
        notifications.publish("PASSWORD_CHANGED", user);
        return Map.of("ok", true);
    }

    public List<User> listUsers() {
        return users.findAll();
    }

    public User setActive(int id, boolean active) {
        User user = users.findById(id);
        if (user == null) {
            throw error(HttpStatus.NOT_FOUND, "La cuenta no existe");
        }
        if ("ADMIN".equals(user.role())) {
            throw error(HttpStatus.BAD_REQUEST, "La cuenta del administrador no se puede desactivar");
        }
        users.updateActive(id, active);
        if (!active) {
            users.deleteSessionsOf(id);
        }
        return users.findById(id);
    }

    // ---------- helpers ----------

    private User currentUser(Integer userId) {
        User user = userId == null ? null : users.findById(userId);
        if (user == null) {
            throw error(HttpStatus.UNAUTHORIZED, "Debes iniciar sesión");
        }
        return user;
    }

    private void checkPassword(String password) {
        if (password == null || password.length() < 6) {
            throw error(HttpStatus.BAD_REQUEST, "La contraseña debe tener al menos 6 caracteres");
        }
    }

    private static String clean(String text) {
        return text == null ? "" : text.trim();
    }

    private static ResponseStatusException error(HttpStatus status, String message) {
        return new ResponseStatusException(status, message);
    }
}