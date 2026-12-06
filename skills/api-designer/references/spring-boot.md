# Spring Boot MVC (Java 25)

Load with the shared rules in `agent.md`.

Use the Spring Boot BOM and the project's Maven or Gradle wrapper. Map JSON through request and response records, apply Jakarta Bean Validation, and use the application's security filter chain and service authorization policy.

```java
@RestController
@RequestMapping("/api/v1/orders")
final class OrderController {
    private final OrderService orders;

    OrderController(OrderService orders) {
        this.orders = orders;
    }

    @GetMapping("/{id}")
    OrderResponse get(@PathVariable UUID id, @AuthenticationPrincipal Jwt caller) {
        // The service queries by id AND the caller's tenant claim and throws NotFound otherwise.
        return orders.findVisibleTo(id, caller.getClaimAsString("tenant_id"));
    }

    @GetMapping
    Page<OrderResponse> list(@AuthenticationPrincipal Jwt caller,
                             @RequestParam(defaultValue = "50") @Min(1) @Max(100) int size,
                             @RequestParam(required = false) String cursor) {
        return orders.listVisibleTo(caller.getClaimAsString("tenant_id"), size, cursor);
    }
}
```

Upload and body limits: `spring.servlet.multipart.max-file-size` and `max-request-size`, plus the server's request-size limit for non-multipart bodies.

Require authentication for these routes in the `SecurityFilterChain`. Enable Problem Details with `spring.mvc.problemdetails.enabled=true` or a `@ControllerAdvice` that returns `ProblemDetail`. Exercise JSON shape, validation, and denial paths with MockMvc and the real security configuration.

