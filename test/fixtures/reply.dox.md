{{-- The answer to a ticket --}}
@system
You help the customers of {{ shop }}.
Prices are in US$ and it's fine to say \o/ or ${shop}.
@if(vip)
{{ name }} is a VIP.
@elseif(orders.length > 1)
{{ name }} has {{ orders.length }} orders.
@end
@end

@user
@each((order, i) in orders)
{{ i + 1 }}. {{ order }}
@else
No orders.
@end

{{ question }}
@end
