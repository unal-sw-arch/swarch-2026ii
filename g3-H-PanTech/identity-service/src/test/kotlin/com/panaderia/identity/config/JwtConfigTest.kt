package com.panaderia.identity.config

import com.nimbusds.jose.jwk.RSAKey
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class JwtConfigTest {
    @Test
    fun `concurrent instances use the same persisted signing key`() {
        val directory = Files.createTempDirectory("identity-jwt-keys")
        val properties = JwtProperties().apply {
            privateKeyPath = directory.resolve("jwt_private.pem").toString()
            publicKeyPath = directory.resolve("jwt_public.pem").toString()
        }
        val start = CountDownLatch(1)
        val executor = Executors.newFixedThreadPool(2)

        try {
            val first = executor.submit<RSAKey> {
                start.await()
                JwtConfig().rsaKey(properties)
            }
            val second = executor.submit<RSAKey> {
                start.await()
                JwtConfig().rsaKey(properties)
            }
            start.countDown()

            val firstKey = first.get(10, TimeUnit.SECONDS)
            val secondKey = second.get(10, TimeUnit.SECONDS)

            assertEquals(firstKey.keyID, secondKey.keyID)
            assertEquals(firstKey.toRSAPublicKey(), secondKey.toRSAPublicKey())
        } finally {
            executor.shutdownNow()
            Files.walk(directory).use { paths ->
                paths.sorted(Comparator.reverseOrder()).forEach { Files.deleteIfExists(it) }
            }
        }
    }

    @Test
    fun `partial persisted key pair fails instead of generating a replacement`() {
        val directory = Files.createTempDirectory("identity-jwt-partial")
        val privateKey = directory.resolve("jwt_private.pem")
        Files.writeString(privateKey, "partial key")
        val properties = JwtProperties().apply {
            privateKeyPath = privateKey.toString()
            publicKeyPath = directory.resolve("jwt_public.pem").toString()
        }

        try {
            assertThrows(IllegalStateException::class.java) {
                JwtConfig().rsaKey(properties)
            }
        } finally {
            Files.walk(directory).use { paths ->
                paths.sorted(Comparator.reverseOrder()).forEach { Files.deleteIfExists(it) }
            }
        }
    }
}
