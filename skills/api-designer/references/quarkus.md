# Quarkus REST (Java 25)

Load with the shared rules in `agent.md`.

```java
@Path("/api/v1/orders")
@Produces(MediaType.APPLICATION_JSON)
@Consumes(MediaType.APPLICATION_JSON)
@Authenticated
public class OrderResource {

    @Inject OrderService orderService;
    @Inject SecurityIdentity identity;
    @Context UriInfo uriInfo;

    @GET
    @Operation(summary = "List the caller's orders")
    public PageResponse<OrderResponse> list(
            @QueryParam("limit") @DefaultValue("50") @Min(1) @Max(100) int limit,
            @QueryParam("cursor") String cursor) {
        return orderService.listForTenant(tenantOf(identity), limit, cursor);
    }

    @POST
    @RolesAllowed("order-writer")
    @APIResponse(responseCode = "201")
    public Response create(@Valid OrderCreateRequest request,
                           @HeaderParam("Idempotency-Key") @NotBlank String idempotencyKey) {
        OrderResponse order = orderService.create(tenantOf(identity), request, idempotencyKey);
        URI location = uriInfo.getAbsolutePathBuilder().path(order.id().toString()).build();
        return Response.created(location).entity(order).build();
    }
}
```

Body and upload limits: `quarkus.http.limits.max-body-size` (and `max-form-attribute-size` for multipart form fields).

Map exceptions to `application/problem+json` with an `ExceptionMapper`. Test with `@TestSecurity` for an allowed role, a denied role, and an unauthenticated request.

