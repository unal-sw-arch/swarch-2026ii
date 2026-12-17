package com.panaderia.identity.config

import com.nimbusds.jose.jwk.RSAKey
import org.springframework.boot.context.properties.ConfigurationProperties
import org.springframework.boot.context.properties.EnableConfigurationProperties
import org.springframework.context.annotation.Bean
import org.springframework.context.annotation.Configuration
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import java.nio.file.attribute.PosixFilePermissions
import java.security.KeyPairGenerator
import java.security.interfaces.RSAPrivateKey
import java.security.interfaces.RSAPublicKey
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

@ConfigurationProperties(prefix = "identity.jwt")
class JwtProperties {
    var issuer: String = "identity-service"
    var audience: String = "panaderia-express"
    var accessTtlSeconds: Long = 900
    var refreshTtlSeconds: Long = 604800
    var privateKeyPath: String = "/run/secrets/jwt_private.pem"
    var publicKeyPath: String = "/run/secrets/jwt_public.pem"
}

/**
 * Carga el par RSA desde el volumen compartido. La inicialización se bloquea
 * entre hilos y procesos para que activo y standby no generen pares distintos.
 */
@Configuration
@EnableConfigurationProperties(JwtProperties::class)
class JwtConfig {
    @Bean
    fun rsaKey(properties: JwtProperties): RSAKey = loadOrCreate(properties)

    private fun loadOrCreate(properties: JwtProperties): RSAKey {
        val privatePath = Path.of(properties.privateKeyPath).toAbsolutePath().normalize()
        val publicPath = Path.of(properties.publicKeyPath).toAbsolutePath().normalize()
        val lockPath = privatePath.resolveSibling("${privatePath.fileName}.lock")
        Files.createDirectories(lockPath.parent)

        return processLocks.computeIfAbsent(lockPath) { ReentrantLock() }.withLock {
            FileChannel.open(lockPath, StandardOpenOption.CREATE, StandardOpenOption.WRITE).use { channel ->
                channel.lock().use {
                    loadOrCreateLocked(privatePath, publicPath)
                }
            }
        }
    }

    private fun loadOrCreateLocked(privatePath: Path, publicPath: Path): RSAKey {
        val privateExists = Files.exists(privatePath)
        val publicExists = Files.exists(publicPath)

        if (privateExists != publicExists) {
            throw IllegalStateException(
                "Incomplete JWT key pair at $privatePath and $publicPath; restore both keys before starting Identity.",
            )
        }

        if (privateExists) {
            val parsed = try {
                RSAKey.parseFromPEMEncodedObjects(Files.readString(privatePath)) as RSAKey
            } catch (ex: Exception) {
                throw IllegalStateException("Could not load the persisted JWT private key.", ex)
            }
            val persistedPublic = try {
                RSAKey.parseFromPEMEncodedObjects(Files.readString(publicPath)) as RSAKey
            } catch (ex: Exception) {
                throw IllegalStateException("Could not load the persisted JWT public key.", ex)
            }
            if (parsed.toRSAPublicKey() != persistedPublic.toRSAPublicKey()) {
                throw IllegalStateException("The persisted JWT public and private keys do not match.")
            }
            return withKeyId(parsed)
        }

        val generator = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }
        val keyPair = generator.generateKeyPair()
        val privateKey = keyPair.private as RSAPrivateKey
        val publicKey = keyPair.public as RSAPublicKey

        writeKey(privatePath, pem("PRIVATE KEY", privateKey.encoded))
        writeKey(publicPath, pem("PUBLIC KEY", publicKey.encoded))

        return withKeyId(RSAKey.Builder(publicKey).privateKey(privateKey).build())
    }

    /**
     * Garantiza que la clave tenga `kid` estable. El `kid` es el thumbprint
     * RFC 7638 de la clave pública, por lo que es igual antes y después de
     * persistirla en PEM y permite que el JWKS y el JWT lo compartan.
     */
    private fun withKeyId(key: RSAKey): RSAKey {
        if (key.keyID != null) return key
        val builder = RSAKey.Builder(key.toRSAPublicKey())
        key.toRSAPrivateKey()?.let { builder.privateKey(it) }
        return builder.keyID(key.computeThumbprint().toString()).build()
    }

    private fun pem(label: String, bytes: ByteArray): String {
        val body = Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(bytes)
        return "-----BEGIN $label-----\n$body\n-----END $label-----\n"
    }

    private fun writeKey(path: Path, content: String) {
        Files.createDirectories(path.parent)
        val temporaryPath = Files.createTempFile(path.parent, "${path.fileName}.", ".tmp")
        try {
            Files.writeString(temporaryPath, content, StandardOpenOption.WRITE, StandardOpenOption.TRUNCATE_EXISTING)
            if (Files.getFileStore(path.parent).supportsFileAttributeView("posix")) {
                Files.setPosixFilePermissions(temporaryPath, PosixFilePermissions.fromString("rw-------"))
            }
            Files.move(temporaryPath, path, StandardCopyOption.ATOMIC_MOVE)
        } finally {
            Files.deleteIfExists(temporaryPath)
        }
    }

    private companion object {
        val processLocks = ConcurrentHashMap<Path, ReentrantLock>()
    }
}
