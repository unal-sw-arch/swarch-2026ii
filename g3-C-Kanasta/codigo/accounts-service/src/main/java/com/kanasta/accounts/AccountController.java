package com.kanasta.accounts;

import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

// REST API of the Accounts Service. The API Gateway adds the X-User-Id header
// after checking the session token.
@RestController
@RequestMapping("/api/accounts")
public class AccountController {

    record RegisterRequest(String name, String email, String password, String phone, String address) {}
    record LoginRequest(String email, String password) {}
    record ProfileRequest(String name, String phone, String address) {}
    record PasswordRequest(String currentPassword, String newPassword) {}
    record ActiveRequest(boolean active) {}
    record SessionResponse(String token, User user) {}

    private final UserService users;

    public AccountController(UserService users) {
        this.users = users;
    }

    @GetMapping("/health")
    public Map<String, String> health() {
        return Map.of("status", "ok");
    }

    @PostMapping("/register")
    @ResponseStatus(HttpStatus.CREATED)
    public SessionResponse register(@RequestBody RegisterRequest body) {
        UserService.SessionResult result = users.register(body.name(), body.email(), body.password(), body.phone(), body.address());
        return new SessionResponse(result.token(), result.user());
    }

    @PostMapping("/login")
    public SessionResponse login(@RequestBody LoginRequest body) {
        UserService.SessionResult result = users.login(body.email(), body.password());
        return new SessionResponse(result.token(), result.user());
    }

    @PostMapping("/logout")
    public Map<String, Boolean> logout(@RequestHeader(value = "Authorization", required = false) String auth) {
        users.logout(auth);
        return Map.of("ok", true);
    }

    // Used by the API Gateway on every request that carries a token
    @GetMapping("/session")
    public User session(@RequestHeader(value = "Authorization", required = false) String auth) {
        return users.session(auth);
    }

    @GetMapping("/me")
    public User me(@RequestHeader(value = "X-User-Id", required = false) Integer userId) {
        return users.me(userId);
    }

    @PutMapping("/me")
    public User updateProfile(@RequestHeader(value = "X-User-Id", required = false) Integer userId,
                              @RequestBody ProfileRequest body) {
        return users.updateProfile(userId, body.name(), body.phone(), body.address());
    }

    @PutMapping("/me/password")
    public Map<String, Boolean> changePassword(@RequestHeader(value = "X-User-Id", required = false) Integer userId,
                                               @RequestBody PasswordRequest body) {
        return users.changePassword(userId, body.currentPassword(), body.newPassword());
    }

    // ---------- admin only (the API Gateway checks the role) ----------

    @GetMapping("/users")
    public List<User> listUsers() {
        return users.listUsers();
    }

    @PutMapping("/users/{id}/active")
    public User setActive(@PathVariable int id, @RequestBody ActiveRequest body) {
        return users.setActive(id, body.active());
    }
}