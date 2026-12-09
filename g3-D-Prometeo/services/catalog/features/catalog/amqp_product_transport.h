#pragma once
#include "product_events.h"
#include <memory>
namespace catalog {
struct RabbitMqConfig {
    std::string url, user, password, tls_ca;
};
// Validación sin efectos de red; los errores nunca incluyen credenciales.
void validate_rabbitmq_config(const RabbitMqConfig& config);
// Una conexión/canal propios y una publicación en vuelo protegida por mutex.
// TLS verifica peer y hostname, exige confirmación positiva y acota esperas.
// Un fallo cierra el canal sin reintentar ese evento; el siguiente puede abrir
// otra conexión. No declara recursos del broker: la topología ya está
// aprovisionada.
class AmqpProductEventTransport final : public ProductEventTransport {
public:
    explicit AmqpProductEventTransport(RabbitMqConfig config);
    ~AmqpProductEventTransport() override;
    AmqpProductEventTransport(const AmqpProductEventTransport&) = delete;
    AmqpProductEventTransport& operator=(const AmqpProductEventTransport&) = delete;
    void publish(const std::string& body) override;
private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};
}
