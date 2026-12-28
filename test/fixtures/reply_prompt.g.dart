// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reply_prompt.dart';

// **************************************************************************
// PromptGenerator
// **************************************************************************

// ignore_for_file: type=lint

extension $ReplyPrompt on ReplyPrompt {
  static final PromptTemplate _template = PromptTemplate(
    'support/reply',
    '{{-- The answer to a ticket --}}\n'
        '@system\n'
        'You help the customers of {{ shop }}.\n'
        'Prices are in US\$ and it\'s fine to say \\o/ or \${shop}.\n'
        '@if(vip)\n'
        '{{ name }} is a VIP.\n'
        '@elseif(orders.length > 1)\n'
        '{{ name }} has {{ orders.length }} orders.\n'
        '@end\n'
        '@end\n'
        '\n'
        '@user\n'
        '@each((order, i) in orders)\n'
        '{{ i + 1 }}. {{ order }}\n'
        '@else\n'
        'No orders.\n'
        '@end\n'
        '\n'
        '{{ question }}\n'
        '@end\n',
  );

  /// The messages of `resources/prompts/support/reply.dox.md`, in the order of the file.
  List<PromptMessage> messages() => _template.render(<String, Object?>{
    'shop': this.shop,
    'vip': this.vip,
    'name': this.name,
    'orders': this.orders,
    'question': this.question,
  });
}
