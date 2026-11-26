#pragma once
#include "domain.h"
#include "../auth/domain.h"
#include <string>
#include <vector>
namespace catalog {
// Salones efectivos de un producto: unión de los salones donde su menú es
// primario y de las asignaciones secundarias del propio producto.
Ids effective_hall_ids(Ids primary_halls, Ids product_halls);
// IDs de productos cuya proyección cambia al reasignar los menús de un salón:
// los del primario anterior y los asignados antes, más los del primario nuevo
// y los asignados explícitamente después. Sin duplicados y ordenados.
Ids affected_product_ids(Ids previous_primary, Ids previous_assigned,
                         Ids current_primary, Ids current_assigned);
// Cuerpo exacto de `product.upserted` del contrato de pedidos. El producto es
// la proyección del evento: id, name, value, active, menuId, categoryId y
// hallIds efectivos.
std::string product_upserted_event(const Json::Value& product, Timestamp occurred_at);
// Frontera de transporte. Las pruebas inyectan un transporte falso; la
// implementación AMQP entrega un cuerpo ya serializado.
class ProductEventTransport {
public:
    virtual ~ProductEventTransport() = default;
    virtual void publish(const std::string& body) = 0;
};
// Publicación best-effort: un fallo de transporte se registra sin propagarse,
// no se reintenta y nunca revierte la respuesta HTTP ya confirmada.
class ProductEventPublisher {
public:
    ProductEventPublisher(ProductEventTransport& transport, Clock clock)
        : transport_(transport), clock_(std::move(clock)) {}
    void publish(const Json::Value& product);
    void bootstrap(const std::vector<Json::Value>& products);
private:
    ProductEventTransport& transport_;
    Clock clock_;
};
}
