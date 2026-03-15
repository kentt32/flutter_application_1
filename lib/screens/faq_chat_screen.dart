import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FaqChatScreen extends StatefulWidget {
  const FaqChatScreen({super.key});

  @override
  State<FaqChatScreen> createState() => _FaqChatScreenState();
}

class _FaqChatScreenState extends State<FaqChatScreen> {
  final _messageController = TextEditingController();
  final List<Map<String, dynamic>> _messages = [];
  bool _isLoading = false;

  final supabase = Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _addBotMessage(
        "Kumusta! Type your question about Misamis Oriental spots, fees, rules, or travel tips.\n\nExamples:\n• How much is Tinago Falls entrance?\n• Where is Enchanted River?");
  }

  void _addBotMessage(String text) {
    setState(() {
      _messages.add({'text': text, 'isUser': false});
    });
  }

  Future<void> _handleSend() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    setState(() {
      _messages.add({'text': text, 'isUser': true});
      _isLoading = true;
    });
    _messageController.clear();

    final answer = await _findExactMatch(text);

    setState(() {
      _isLoading = false;
      if (answer != null) {
        _addBotMessage(answer);
      } else {
        _addBotMessage(
            "Wala ko'y exact answer sa imong pangutana.\n\nGusto nimo i-send ni sa support team? Pwede ka mag-type og dugang detail o i-tap ang button sa ibaba para ma-send sa WhatsApp / email.");
        // You can show WhatsApp / email buttons here if you want
      }
    });
  }

  Future<String?> _findExactMatch(String userInput) async {
    final lowerInput = userInput.toLowerCase().trim();

    try {
      // Modern Supabase v2+ syntax — no .execute()
      final response =
          await supabase.from('faqs').select('question, answer, keywords');

      final faqs = response as List<dynamic>? ?? [];

      for (final faq in faqs) {
        final q = (faq['question'] as String?)?.toLowerCase() ?? '';
        final keywords = (faq['keywords'] as List?)?.cast<String>() ?? [];

        // Match if user input contains question OR question contains input OR any keyword matches
        if (lowerInput.contains(q) ||
            q.contains(lowerInput) ||
            keywords.any((kw) => lowerInput.contains(kw.toLowerCase()))) {
          return faq['answer'] as String?;
        }
      }

      return null; // No match
    } catch (e) {
      debugPrint('FAQ fetch error: $e');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('GeoRoute FAQ'),
        backgroundColor: const Color(0xFF1565FF),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _messages.length + (_isLoading ? 1 : 0),
              itemBuilder: (context, index) {
                if (_isLoading && index == _messages.length) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }

                final msg = _messages[index];
                final isUser = msg['isUser'] as bool;
                return Align(
                  alignment:
                      isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: isUser ? Colors.blue[100] : Colors.grey[200],
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      msg['text'] as String,
                      style: TextStyle(
                          color: isUser ? Colors.blue[900] : Colors.black87),
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    decoration: InputDecoration(
                      hintText: 'Ask about fees, location, rules...',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(30)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 14),
                    ),
                    onSubmitted: (_) => _handleSend(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.send, color: Color(0xFF1565FF)),
                  onPressed: _handleSend,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
