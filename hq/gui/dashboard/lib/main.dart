import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'browser.dart' as browser;
import 'recipe_model.dart';

/// The API runs on the same machine that served this page, so the dashboard works
/// from whichever laptop and network it's hosted on without a rebuild.
final String apiBase = 'http://${Uri.base.host}:10498';

void main() {
  runApp(MyApp());
}

class MyApp extends StatelessWidget {

  // Set the name of the webpage
  static const appTitle = 'Dashboard';

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appTitle,
      theme: ThemeData(
        primarySwatch: Colors.blue,
      ),
      home: MyHomePage(title: appTitle),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;
  @override
  _MyHomePageState createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  List<String> recipes = [];
  List<Map<String, dynamic>> recipeIndex = [];
  int _selectedIndex = 0;
  late final RecipeSelection _selection = RecipeSelection(load: _loadRecipe);
  late final StateSync _stateSync = StateSync(_selection);
  static const TextStyle optionStyle =
      TextStyle(fontSize: 30, fontWeight: FontWeight.bold);

  List<Widget> _widgetOptions() => <Widget>[
    // Recipes page (grouped/searchable list <-> graph)
    RecipesPage(
      index: recipeIndex,
      fallbackPaths: recipes,
      onOpen: _fetchRecipeDetails,
      selection: _selection,
    ),
    // Relationship counter page
    Scaffold(
      appBar: AppBar(title: const Text('Relationship time')),
      body: Center(
        child: ElevatedButton(
          onPressed: fetchRelationshipTime,
          child: const Text('Get relationship time'),
        ),
      ),
    ),
    // Why is Emily so great page
    Scaffold(
      appBar: AppBar(title: const Text('Why is Emily so great?')),
      body: Center(
        child: ElevatedButton(
          onPressed: fetchWhyEmilyIsGreat,
          child: const Text('Go on then, tell me'),
        ),
      ),
    ),
    // Reviews page
    Scaffold(
      appBar: AppBar(title: const Text('Reviews')),
      body: const Center(
        child: Text('Reviews still under development...', style: optionStyle),
      ),
    ),
  ];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  void initState() {
    super.initState();
    fetchRecipes();
    fetchRecipeIndex();
    _stateSync.load();
  }

  @override
  void dispose() {
    _stateSync.dispose();
    _selection.dispose();
    super.dispose();
  }

  Future<void> fetchRecipes() async {
    final response = await http.get(Uri.parse('$apiBase/recipes'), headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      });
    if (response.statusCode == 200) {
      setState(() {
        recipes = List<String>.from(json.decode(utf8.decode(response.bodyBytes)));
      });
    } else {
      throw Exception('Failed to load recipes');
    }
  }

  Future<void> fetchRecipeIndex() async {
    try {
      final response = await http.get(
        Uri.parse('$apiBase/recipe-index'),
        headers: {'Accept': 'application/json'},
      );
      if (response.statusCode == 200) {
        final List<dynamic> data = json.decode(utf8.decode(response.bodyBytes));
        if (!mounted) return;
        setState(() {
          recipeIndex = data.cast<Map<String, dynamic>>();
        });
      }
    } catch (e) {
      // Older backend without the index endpoint: the Recipes page falls back
      // to plain paths from fetchRecipes().
      print('Error fetching recipe index: $e');
    }
  }

  Future<LoadedRecipe?> _loadRecipe(String recipeId) async {
    try {
      String denestedRecipeId = recipeId.replaceAll("/", "..");
      final response =
          await http.get(Uri.parse('$apiBase/recipes/$denestedRecipeId'));

      if (response.statusCode != 200) {
        throw Exception('Failed to load recipe details');
      }

      final Map<String, dynamic> data = json.decode(utf8.decode(response.bodyBytes));
      final recipe = data["recipe"];
      final String raw = (data["raw"] ?? data["recipe"] ?? "").toString();
      final String title = (data["name"] ?? recipeId).toString();
      if (recipe is Map<String, dynamic>) {
        return LoadedRecipe(
            title: (recipe["name"] ?? title).toString(),
            recipe: recipe,
            raw: raw);
      }
      return LoadedRecipe(title: title, recipe: null, raw: raw);
    } catch (e) {
      print('Error fetching recipe details: $e');
      return null;
    }
  }

  Future<void> _fetchRecipeDetails(String recipeId) async {
    final loaded = await _loadRecipe(recipeId);
    if (loaded == null || !mounted) return;
    if (_selection.contains(recipeId)) _selection.remember(recipeId, loaded);
    final recipe = loaded.recipe;
    final raw = loaded.raw;

    if (recipe != null) {
      // Structured, scalable view
      showDialog(
        context: context,
        builder: (context) => RecipeDetailDialog(
          title: loaded.title,
          recipe: recipe,
          settings: _selection.settings[recipeId],
          onSettingsChanged: (s) => _selection.setSettings(recipeId, s),
          selected: _selection.contains(recipeId),
          onSelectedChanged: (_) => _selection.toggle(recipeId, loaded),
          onEdit: () {
            Navigator.pop(context);
            _showRecipeEditDialog(recipeId, raw);
          },
        ),
      );
    } else {
      // Fallback: YAML didn't parse into a mapping — show the raw text
      showDialog(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: Text(loaded.title),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.6,
              ),
              child: SingleChildScrollView(child: Text(raw)),
            ),
            actions: [
              TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _showRecipeEditDialog(recipeId, raw);
                  },
                  child: const Text("edit")),
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("close")),
            ],
          );
        },
      );
    }
  }

  void _showRecipeEditDialog(String recipeId, String currentContent) {
    showDialog(
      context: context,
      builder: (context) => RecipeEditDialog(
        recipeId: recipeId,
        initialContent: currentContent,
        onSave: (content) => _updateRecipe(recipeId, content),
      ),
    ).then((_) {
      // Re-open the (now updated) structured view after the editor closes.
      if (mounted) _fetchRecipeDetails(recipeId);
    });
  }

  Future<bool> _updateRecipe(String recipeId, String content) async {
    try {
      String denestedRecipeId = recipeId.replaceAll("/", "..");
      final response = await http.put(
        Uri.parse('$apiBase/recipes/$denestedRecipeId'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'content': content}),
      );
      if (response.statusCode != 200) {
        print('Failed to update recipe: ${response.statusCode}');
        return false;
      }
      return true;
    } catch (e) {
      print('Error updating recipe: $e');
      return false;
    }
  }

  Future<void> fetchRelationshipTime() async {
    try {
      final response = await http.get(Uri.parse('$apiBase/relationship_time'));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = json.decode(utf8.decode(response.bodyBytes));
        showDialog(
            context: context,
            builder: (context) {
              return AlertDialog(
                title: const Text("Relationship time"),
                content: Text(data["time"]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text("close"))
                ],
              );
            });
      } else {
        throw Exception('Failed to load relationship time');
      }
    } catch (e) {
      print('Error fetching relationship time: $e');
    }
  }

  Future<void> fetchWhyEmilyIsGreat() async {
    try {
      final response = await http.get(Uri.parse('$apiBase/why_emily_is_great'));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = json.decode(utf8.decode(response.bodyBytes));
        showDialog(
            context: context,
            builder: (context) {
              return AlertDialog(
                title: const Text("One reason is:"),
                content: Text(data["reason"]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text("close"))
                ],
              );
            });
      } else {
        throw Exception('Failed to load why Emily is great');
      }
    } catch (e) {
      print('Error fetching why Emily is great: $e');
    }
  }

  void _show2025BirthdayDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Happy Birthday Mama! 🎉',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 24)),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/birthday-bom-2025.jpg',
                    height: 500,
                    errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.cake, size: 100, color: Colors.pink),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Happy birthday mi amor ❤️',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'You\'ve achieved so much this year, I\'m so proud of you! You have surpassed most commercial food establishments, despite the oven; grown the family considerably (particularly in the sighthound direction); and started on the path of being a veterinary mogul of Wagga; just to name a few!',
                   style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'I love our life together, and planning for and building our future is the most exciting and rewarding project I have ever been a part of. I am perpetually honoured you chose me, because you are the most amazing person I have ever met. You have your shit more together than most people I know, regardless of age, and you always think for yourself; which alone make you a force to be reckoned with. I am not surprised one bit that they see you as a suitable succession plan for the clinic!',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Then there\'s all the other stuff. You\'re beautiful, smart and friendly; you have such a strong natural aptitude for animal handling and psychology; you bring us little sickly new members of the family and nurse them back to health (then harvest their broken parts as museum artefacts); you keep our house running smoothly and so well stocked and organised; the list will go on as long as I keep sitting here...',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'I love you ∞ + 1',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('kthxbai'),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  void _show2025AnniversaryDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Happy Anniversary! 💍'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/anniversary-2025.jpg',
                    height: 500,
                    errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.cake, size: 100, color: Colors.pink),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Happy 8 years mi amor ❤️',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "I don't like thinking about my life without you, because I don't like being sad, but for the sake of this card I did, and the simulation was bleak and depressing 😞",
                   style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "You have brought so many incredible things to my life over the years, and it continues to this day. On one end of the spectrum, things as mundane as my organisational and time management skills have improved where they never really had before; while on the other, we have a legit family together and I feel like a real dad. Then there's all my newfound knowledge of medical and animal things which make people think I'm cool and relatable, there's all the culinary lessons you've given me, the support and opportunity to do my silly projects and waste time seasoning my pans, all the random experiments we do together, the free reign over the workshop, the time and space for my excessive coffee routines, the delicious brown onion steak sauce (and all other dishes too he just deserves a shoutout), and of course, Babos",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 15),
                  const Text(
                    "You're my best friend in the world, and my motivation for pretty much everything. Actually that puts a lot on you; really it's that I don't need to work to motivate myself to do stuff when you're around. I want to make and eat good food with you, I want to go out for walks and exercise with you, I want to cuddle up and watch movies with you, and I just want to spend all my time with you; and when you're gone it all just falls away. Honestly that song \"Ain't no sunshine (when she's gone)\" is bang on",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "You're my whole thing, and I can't wait to see where we end up together. Nobody could ever come close to you, I wish I could let you inside my brain and show you because everyone else is dumb bitches I tell you hwat, I can't believe you're real",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "Be mine forever?",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Love you ∞ + 1',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('okay let\'s wrap this up'),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  void _show3kMillenniversaryDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Happy 3000 days'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/3k-millenniversary.jpg',
                    height: 500,
                    errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.cake, size: 100, color: Colors.pink),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Happy 3000 days mi amor ❤️',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "I love you so much. Regardless of how busy, stressful, or chaotic life has been, I have never doubted that you are the one I want to spend my life with. You are the most incredible person I have ever met, and I am still in awe of how good you are at everything you do.",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "What we've built together is the envy of many, and I am regularly reminded of how lucky I am to have found someone who supports my dreams and silly ideas so strongly. As cliched as it is, I really think we can do just about anything we set our minds to, and we're only just getting started.",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "For all the times I have not properly shown my love and appreciation for you, I am sorry. I tend to shut down a bit when I get stressed, and I hate that you are usually the one who suffers the consequences. This is the biggest thing I want to improve about myself at the moment, because you, the love we have, and the life we live, deserve to be cherished, always.",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Love you ∞ + 1, silly beautiful clever perfect girl',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text("By closing this dialog I acknowledge that papa loves mama the most"),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  void _show2026BirthdayDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Happy Birthday mi amor!'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/2026-bday.jpg',
                    height: 500,
                    errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.cake, size: 100, color: Colors.pink),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Happy birthday my love ❤️',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "I'm so proud of you and your achievements this past year. We really are living the dream, and that's all thanks to you and your hard work.",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "We have so much to learn about our new land and new family members, and I'm so excited to do it together and continue to build our little empire. I'm also excited to cook more delicious food together, it's always my faourite part of the day (even when it fails miserably), and it seems like increasingly much will be grown on our land in the future! Despite the fact that you really carry the team sometimes, I still feel like we make a really great team.",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    "I hope this next year brings continued professional and parental growth (more money, more kids), and maybe no more Udon 🤷",
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'I love you ∞ + 1, always',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text("Wow you're right, I am the best and coolest person to ever live"),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  void _show2026AnniversaryDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Happy Anniversary! 💍'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // TODO: replace with anniversary image asset
                  const Icon(Icons.favorite, size: 100, color: Colors.pink),
                  const SizedBox(height: 16),
                  const Text(
                    // TODO: fill in anniversary greeting
                    'Happy Anniversary mi amor ❤️',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  // TODO: fill in anniversary message paragraphs
                  const SizedBox(height: 16),
                  const Text(
                    'Love you ∞ + 1',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('kthxbai'),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  void _show2026ChristmasDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Merry Christmas! 🎄'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CardPhotoCarousel(
                    images: [
                      'assets/xmas-2025/buddas.png',
                      'assets/xmas-2025/dress.png',
                      'assets/xmas-2025/whip.png',
                    ],
                    fallback: Icon(Icons.park, size: 100, color: Colors.green),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    // TODO: fill in Christmas greeting
                    'Merry Christmas mi amor ❤️',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  // TODO: fill in Christmas message paragraphs
                  const SizedBox(height: 16),
                  const Text(
                    'Love you ∞ + 1',
                    style: TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('kthxbai'),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  /// One of the card bubbles stacked in the bottom right corner, newest at the bottom
  Widget _cardBubble(Color? color, IconData icon, VoidCallback onTap,
      {Color? iconColor = Colors.pink}) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                spreadRadius: 1,
                blurRadius: 3,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Icon(icon, color: iconColor, size: 30),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        leading: Builder(
          builder: (context) {
            return IconButton(
              icon: const Icon(Icons.menu),
              onPressed: () {
                Scaffold.of(context).openDrawer();
              },
            );
          },
        ),
      ),
      body: Stack(
        children: [
          _widgetOptions()[_selectedIndex],
          Positioned(
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _cardBubble(Colors.pink[100], Icons.cake, _show2025BirthdayDialog),
                _cardBubble(Colors.cyan[100], Icons.favorite, _show2025AnniversaryDialog),
                _cardBubble(Colors.deepPurple[400], Icons.three_k, _show3kMillenniversaryDialog),
                _cardBubble(Colors.pink[300], Icons.cake, _show2026BirthdayDialog),
                _cardBubble(Colors.cyan[300], Icons.all_inclusive, _show2026AnniversaryDialog),
                _cardBubble(Colors.green[300], Icons.park, _show2026ChristmasDialog,
                    iconColor: Colors.red[700]),
              ],
            ),
          ),
        ],
      ),
      drawer: Drawer(
        // Add a ListView to the drawer. This ensures the user can scroll
        // through the options in the drawer if there isn't enough vertical
        // space to fit everything.
        child: ListView(
          // Important: Remove any padding from the ListView.
          padding: EdgeInsets.zero,
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(
                color: Colors.blue,
              ),
              child: Text('Drawer Header'),
            ),
            ListTile(
              title: const Text('Recipes'),
              selected: _selectedIndex == 0,
              onTap: () {
                // Update the state of the app
                _onItemTapped(0);

                // Then close the drawer
                Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text('Relationship counter'),
              selected: _selectedIndex == 1,
              onTap: () {
                // Update the state of the app
                _onItemTapped(1);
                // Then close the drawer
                Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text('Why is Emily so great?'),
              selected: _selectedIndex == 2,
              onTap: () {
                // Update the state of the app
                _onItemTapped(2);
                // Then close the drawer
                Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text('Reviews'),
              selected: _selectedIndex == 3,
              onTap: () {
                // Update the state of the app
                _onItemTapped(3);
                // Then close the drawer
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recipe rendering + scaling
// ---------------------------------------------------------------------------

/// One display block of a `notes:` string: either a reflowed prose paragraph or
/// a chunk the author laid out by hand, kept verbatim.
/// Photos for a card, one at a time: swipe, or click the arrows or dots to move
/// between them.
class CardPhotoCarousel extends StatefulWidget {
  const CardPhotoCarousel({
    super.key,
    required this.images,
    required this.fallback,
    this.height = 500,
  });

  final List<String> images;

  /// Shown in place of a photo that fails to load
  final Widget fallback;
  final double height;

  @override
  State<CardPhotoCarousel> createState() => _CardPhotoCarouselState();
}

class _CardPhotoCarouselState extends State<CardPhotoCarousel> {
  final _controller = PageController();
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    _controller.animateToPage(page,
        duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
  }

  /// Opens the photos full screen at the current one, and on closing leaves the
  /// carousel on whichever photo the viewer was showing.
  Future<void> _openViewer() async {
    final page = await showDialog<int>(
      context: context,
      barrierColor: Colors.black,
      builder: (context) => PhotoViewer(
        images: widget.images,
        initialPage: _page,
        fallback: widget.fallback,
      ),
    );
    if (page != null && page != _page && mounted) _controller.jumpToPage(page);
  }

  Widget _arrow(IconData icon, int target) {
    return Material(
      color: Colors.black38,
      shape: const CircleBorder(),
      child: IconButton(
        icon: Icon(icon, color: Colors.white),
        onPressed: () => _goTo(target),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final last = widget.images.length - 1;
    // A fixed size: AlertDialog sizes its content by intrinsic width, which a PageView
    // can't report, and leaving room for the dots keeps them on screen on a phone.
    return SizedBox(
      width: min(screen.width - 160, 600.0),
      height: min(widget.height, screen.height * 0.55) + 28,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                PageView(
                  controller: _controller,
                  onPageChanged: (page) => setState(() => _page = page),
                  children: [
                    for (final image in widget.images)
                      MouseRegion(
                        cursor: SystemMouseCursors.zoomIn,
                        child: GestureDetector(
                          onTap: _openViewer,
                          child: Image.asset(
                            image,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) =>
                                Center(child: widget.fallback),
                          ),
                        ),
                      ),
                  ],
                ),
                if (_page > 0)
                  Positioned(left: 4, child: _arrow(Icons.chevron_left, _page - 1)),
                if (_page < last)
                  Positioned(right: 4, child: _arrow(Icons.chevron_right, _page + 1)),
                Positioned(
                  top: 4,
                  right: 4,
                  child: Material(
                    color: Colors.black38,
                    shape: const CircleBorder(),
                    child: IconButton(
                      icon: const Icon(Icons.fullscreen, color: Colors.white),
                      tooltip: 'Full screen',
                      onPressed: _openViewer,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i <= last; i++)
                GestureDetector(
                  onTap: () => _goTo(i),
                  child: Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == _page ? Colors.green[700] : Colors.grey[400],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

/// Card photos filling the screen: pinch, scroll or double-tap to zoom, drag to pan,
/// and swipe or use the arrows to move between them. Flutter paints images onto a
/// canvas, so the browser's own "save image" menu can't see them; the buttons open
/// or download the photo file itself. Pops with the page it was showing.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.images,
    required this.fallback,
    this.initialPage = 0,
  });

  final List<String> images;
  final Widget fallback;
  final int initialPage;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  static const _doubleTapScale = 2.5;

  late final _controller = PageController(initialPage: widget.initialPage);
  late final _zooms = [
    for (final _ in widget.images) TransformationController(),
  ];
  late int _page = widget.initialPage;
  Offset _doubleTapAt = Offset.zero;
  bool _wasZoomed = false;

  /// Swiping between photos is off while zoomed in, so a drag pans the photo instead
  bool get _zoomed => _zooms[_page].value.getMaxScaleOnAxis() > 1.01;

  @override
  void initState() {
    super.initState();
    for (final zoom in _zooms) {
      zoom.addListener(_onZoomChanged);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final zoom in _zooms) {
      zoom.dispose();
    }
    super.dispose();
  }

  void _onZoomChanged() {
    if (_zoomed != _wasZoomed) setState(() => _wasZoomed = _zoomed);
  }

  void _goTo(int page) {
    if (page < 0 || page >= widget.images.length) return;
    _controller.animateToPage(page,
        duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
  }

  void _toggleZoom() {
    final zoom = _zooms[_page];
    if (_zoomed) {
      zoom.value = Matrix4.identity();
    } else {
      // Scale about the tapped point, so it stays under the finger
      final p = _doubleTapAt;
      zoom.value = Matrix4.identity()
        ..translate(-p.dx * (_doubleTapScale - 1), -p.dy * (_doubleTapScale - 1))
        ..scale(_doubleTapScale);
    }
  }

  String get _url => browser.assetUrl(widget.images[_page]);

  void _openInNewTab() => browser.openInNewTab(_url);

  void _download() =>
      browser.download(_url, widget.images[_page].split('/').last);

  Widget _button(IconData icon, String tooltip, VoidCallback onPressed) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: IconButton(
        icon: Icon(icon, color: Colors.white),
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final last = widget.images.length - 1;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _goTo(_page - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _goTo(_page + 1),
      },
      child: Focus(
        autofocus: true,
        child: Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              PageView(
                controller: _controller,
                physics: _wasZoomed ? const NeverScrollableScrollPhysics() : null,
                onPageChanged: (page) {
                  // Leave the photo we're moving away from unzoomed for next time
                  _zooms[_page].value = Matrix4.identity();
                  setState(() => _page = page);
                },
                children: [
                  for (var i = 0; i <= last; i++)
                    GestureDetector(
                      onDoubleTapDown: (details) =>
                          _doubleTapAt = details.localPosition,
                      onDoubleTap: _toggleZoom,
                      child: InteractiveViewer(
                        transformationController: _zooms[i],
                        maxScale: 6,
                        child: SizedBox.expand(
                          child: Image.asset(
                            widget.images[i],
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) =>
                                Center(child: widget.fallback),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (_page > 0 && !_wasZoomed)
                Positioned(
                  left: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _button(Icons.chevron_left, 'Previous', () => _goTo(_page - 1)),
                  ),
                ),
              if (_page < last && !_wasZoomed)
                Positioned(
                  right: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _button(Icons.chevron_right, 'Next', () => _goTo(_page + 1)),
                  ),
                ),
              Positioned(
                top: 8,
                right: 8,
                child: SafeArea(
                  child: Row(
                    children: [
                      if (_wasZoomed) ...[
                        _button(Icons.zoom_out_map, 'Reset zoom', _toggleZoom),
                        const SizedBox(width: 8),
                      ],
                      _button(Icons.open_in_new, 'Open in new tab', _openInNewTab),
                      const SizedBox(width: 8),
                      _button(Icons.download, 'Save', _download),
                      const SizedBox(width: 8),
                      _button(Icons.close, 'Close',
                          () => Navigator.of(context).pop(_page)),
                    ],
                  ),
                ),
              ),
              Positioned(
                bottom: 16,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Text(
                    '${_page + 1} / ${widget.images.length}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotesBlock {
  const _NotesBlock(this.text,
      {required this.preformatted, this.heading = false});

  final String text;
  final bool preformatted;

  /// A line that stood alone as a heading: rendered on its own line, bold,
  /// tight against the paragraph it introduces.
  final bool heading;
}

/// The heading text of a line that stands alone as one — `## Foo`, or a line
/// that is entirely bold, `**Foo**` — or null when the line is ordinary prose.
String? _headingText(String line) {
  final l = line.trim();
  final atx = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(l);
  if (atx != null) return atx.group(1)!.trim();
  // `[^*]+`, not `.+?`: a line of two separate bold runs — `**a** and **b**`
  // — is a sentence, not a heading.
  final bold = RegExp(r'^\*\*([^*]+)\*\*:?$').firstMatch(l);
  if (bold != null) return bold.group(1)!.trim();
  return null;
}

/// Inline markdown — `**bold**`, `*italic*` / `_italic_`, `` `code` `` — as
/// spans over [base].
///
/// Deliberately small rather than a markdown package: the notes are prose with
/// the occasional emphasis, and a full renderer would have to be taught the
/// unwrapping and preformatted rules above before it agreed with them. The
/// italic lookarounds keep `snake_case` and mid-word asterisks literal.
List<InlineSpan> _mdSpans(String text, TextStyle base) {
  final pattern = RegExp(
      r'\*\*(.+?)\*\*|(?<![A-Za-z0-9])[*_](.+?)[*_](?![A-Za-z0-9])|`(.+?)`');
  final spans = <InlineSpan>[];
  var i = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > i) spans.add(TextSpan(text: text.substring(i, m.start)));
    if (m.group(1) != null) {
      spans.add(TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.bold)));
    } else if (m.group(2) != null) {
      spans.add(TextSpan(
          text: m.group(2),
          style: const TextStyle(fontStyle: FontStyle.italic)));
    } else {
      spans.add(TextSpan(
          text: m.group(3), style: const TextStyle(fontFamily: 'monospace')));
    }
    i = m.end;
  }
  if (i < text.length) spans.add(TextSpan(text: text.substring(i)));
  return spans;
}

/// Split a YAML block scalar into display blocks, undoing its hard wrapping.
///
/// The notes in the recipe files are wrapped at ~95 columns so the YAML stays
/// readable, but the UI box is as wide as the window, so wrapping twice at two
/// different widths is what makes them hard to read. Prose paragraphs are
/// therefore rejoined into one long line and left to the widget to wrap; blank
/// lines survive as paragraph breaks.
///
/// A paragraph is only treated as prose when every line sits flush at column
/// zero and none of them opens like a list item. Anything indented or bulleted
/// was aligned by hand — the sourdough (A)/(B) key, for instance — so its line
/// breaks are meaningful and are kept exactly as written.
List<_NotesBlock> _reflowNotes(String notes) {
  final blocks = <_NotesBlock>[];
  for (final chunk in notes.trim().split(RegExp(r'\n[ \t]*\n'))) {
    final lines = chunk.split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) continue;
    final indents =
        lines.map((l) => l.length - l.trimLeft().length).toSet().toList();
    final isProse = indents.length == 1 &&
        indents.first == 0 &&
        !lines.any(_looksLikeListItem);
    if (isProse) {
      var body = lines;
      final head = _headingText(lines.first);
      if (head != null) {
        blocks.add(_NotesBlock(head, preformatted: false, heading: true));
        body = lines.sublist(1);
      }
      if (body.isNotEmpty) {
        blocks.add(_NotesBlock(body.map((l) => l.trim()).join(' '),
            preformatted: false));
      }
    } else {
      final base = indents.reduce(min);
      blocks.add(_NotesBlock(
        lines.map((l) => l.substring(base)).join('\n').trimRight(),
        preformatted: true,
      ));
    }
  }
  return blocks;
}

/// Whether a line opens like a bullet or an enumerator — `- x`, `* x`, `(A) x`,
/// `1. x` — and so starts a new visual line rather than continuing a sentence.
bool _looksLikeListItem(String line) =>
    RegExp(r'^\s*([-*•]|\(?[A-Za-z0-9]{1,2}[.)])\s').hasMatch(line);

/// Copy `text` to the clipboard, or show it to copy by hand when the browser
/// won't let us.
Future<bool> _copyText(BuildContext context, String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    if (!context.mounted) return false;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Couldn't copy — select it here"),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('close')),
        ],
      ),
    );
    return false;
  }
}

/// The ▾ in an amount box, picking which ingredient the amount is of.
Widget _scaleByMenu(ScaledRecipe scaled, ValueChanged<String> onSelected) =>
    PopupMenuButton<String>(
      tooltip: 'scale by…',
      icon: const Icon(Icons.arrow_drop_down),
      initialValue: scaled.option?.key,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final o in scaled.options)
          PopupMenuItem(value: o.key, child: Text(scaled.labelOf(o))),
      ],
    );

/// The amount box for scaling a recipe: what it's scaled by, how much of that
/// you have, and the resulting scale.
class _ScaleField extends StatelessWidget {
  const _ScaleField({
    required this.scaled,
    required this.controller,
    required this.onChanged,
  });

  final ScaledRecipe scaled;
  final TextEditingController controller;
  final ValueChanged<ScaledRecipe> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: scaled.labelOf(scaled.option!),
              isDense: true,
              border: const OutlineInputBorder(),
              suffixIcon: scaled.options.length > 1
                  ? _scaleByMenu(
                      scaled, (key) => onChanged(scaled.withOption(key)))
                  : null,
            ),
            onChanged: (text) => onChanged(scaled.withAmount(text)),
          ),
        ),
        const SizedBox(width: 12),
        Text('×${fmtNum(scaled.scale)}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        if (!scaled.isDefault)
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            tooltip: 'reset to original',
            onPressed: () => onChanged(scaled.reset()),
          ),
      ],
    );
  }
}

/// A small grey `T-3h20` before a step that says when it starts.
InlineSpan _tMinusChip(int tMinus) => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: Colors.grey[200],
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(formatTMinus(tMinus),
            style: const TextStyle(fontSize: 11, color: Colors.black54)),
      ),
    );

/// A scrollable, structured recipe view with an optional scaling control.
class RecipeDetailDialog extends StatefulWidget {
  const RecipeDetailDialog({
    super.key,
    required this.title,
    required this.recipe,
    required this.onEdit,
    this.settings,
    this.onSettingsChanged,
    this.selected = false,
    this.onSelectedChanged,
  });

  final String title;
  final Map<String, dynamic> recipe;
  final VoidCallback onEdit;

  /// The variant and scale to open with (e.g. what was set before going into
  /// the editor), and where to report them as they change.
  final RecipeSettings? settings;
  final ValueChanged<RecipeSettings>? onSettingsChanged;

  /// Whether the recipe is in the recipes page's selection. The toggle is only
  /// offered when [onSelectedChanged] is given.
  final bool selected;
  final ValueChanged<bool>? onSelectedChanged;

  @override
  State<RecipeDetailDialog> createState() => _RecipeDetailDialogState();
}

class _RecipeDetailDialogState extends State<RecipeDetailDialog> {
  late ScaledRecipe _scaled;
  late final TextEditingController _amountController;
  late bool _selected = widget.selected;
  bool _copied = false;
  Timer? _copiedTimer;

  double get _scale => _scaled.scale;

  /// Whether the components list says where the variant body goes, via a
  /// `- variants: here` entry standing in for it. Without one the variants come
  /// first, straight after the scaling control.
  bool get _hasVariantMarker {
    final comps = widget.recipe['components'];
    return comps is List && comps.any(isVariantMarker);
  }

  @override
  void initState() {
    super.initState();
    _scaled = ScaledRecipe(
        widget.recipe, widget.settings ?? const RecipeSettings());
    _amountController = TextEditingController(text: _scaled.amount);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _update(ScaledRecipe next) {
    setState(() {
      _scaled = next;
      if (_amountController.text != next.amount) {
        _amountController.text = next.amount;
      }
    });
    widget.onSettingsChanged?.call(next.savedSettings);
  }

  /// Switch variants, keeping the amount you typed rather than the scale.
  ///
  /// Variants can differ in their basis (and so in its reference amount), but
  /// the amount in the box is how much of the thing you actually have, which
  /// doesn't change just because you picked a different method — so re-derive
  /// the scale from it against the new reference.
  void _selectVariant(int index) => _update(_scaled.withVariant(index));

  Future<void> _copyIngredients() async {
    final ok = await _copyText(context, ingredientLines([_scaled]).join('\n'));
    if (!ok || !mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    final variants = _scaled.variants;
    final children = <Widget>[];

    final yieldText = recipe['yield']?.toString();
    if (yieldText != null && yieldText.trim().isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          yieldText,
          style: const TextStyle(
              fontStyle: FontStyle.italic, color: Colors.black54),
        ),
      ));
    }

    final source = recipe['source']?.toString();
    if (source != null && source.trim().isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          'source: $source',
          style: const TextStyle(fontSize: 12, color: Colors.blue),
        ),
      ));
    }

    // Scaling control, by the basis or any other ingredient with an amount.
    if (_scaled.option != null) {
      children.add(Card(
        color: Colors.blue[50],
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: _ScaleField(
            scaled: _scaled,
            controller: _amountController,
            onChanged: _update,
          ),
        ),
      ));
      children.add(const SizedBox(height: 4));
    }

    final variantBody =
        variants.isEmpty ? const <Widget>[] : _variantWidgets(_scaled.variant!);

    if (!_hasVariantMarker) children.addAll(variantBody);

    // Shared ingredients, steps and components — the parts every variant uses.
    children.addAll(_scopeWidgets(recipe, variantBody: variantBody));

    // Top-level notes.
    final notes = recipe['notes']?.toString();
    if (notes != null && notes.trim().isNotEmpty) {
      children.add(const Divider());
      children.add(_sectionHeader('Notes'));
      children.add(_notesWidget(notes));
    }

    if (children.isEmpty) {
      children.add(const Text('(empty recipe)'));
    }

    // Track the window width so the notes boxes wrap where the window does,
    // rather than at whatever column the YAML happens to be wrapped at.
    final media = MediaQuery.of(context);
    final width = min(media.size.width - 80, 1100.0);

    return AlertDialog(
      title: Text(widget.title),
      // The default insets assume a narrow dialog; shrink them so the content
      // width above is what actually decides how wide the dialog gets.
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      content: SizedBox(
        width: width,
        height: media.size.height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Outside the scroll view: switching variants is a control, so it
            // stays put rather than scrolling away mid-recipe.
            if (variants.length > 1) _variantSelector(variants),
            Expanded(
              // One selection region over the whole body, so you can drag
              // across steps and notes and copy what you select.
              child: SelectionArea(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        IconButton(
          icon: Icon(_copied ? Icons.check : Icons.content_copy),
          tooltip: 'copy ingredient list',
          onPressed: _copyIngredients,
        ),
        if (widget.onSelectedChanged != null)
          IconButton(
            icon: Icon(
                _selected ? Icons.playlist_add_check : Icons.playlist_add),
            color: _selected ? Colors.indigo : null,
            tooltip: _selected ? 'remove from selection' : 'add to selection',
            onPressed: () {
              setState(() => _selected = !_selected);
              widget.onSelectedChanged!(_selected);
              widget.onSettingsChanged?.call(_scaled.savedSettings);
            },
          ),
        TextButton(onPressed: widget.onEdit, child: const Text('edit')),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('close')),
      ],
    );
  }

  /// Horizontally scrolling chip bar for picking a variant.
  Widget _variantSelector(List<Map> variants) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: variants.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (context, i) => Center(
              child: ChoiceChip(
                label: Text(variantName(variants[i], i)),
                selected: i == _scaled.variantIndex,
                onSelected: (_) => _selectVariant(i),
              ),
            ),
          ),
        ),
      );

  /// The selected variant's own body, headed by its name so it's clear which
  /// part of the page the chips above just swapped out.
  List<Widget> _variantWidgets(Map variant) {
    final widgets = <Widget>[
      const Divider(),
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text(
          variantName(variant, _scaled.variantIndex),
          style: const TextStyle(
              fontWeight: FontWeight.bold, fontSize: 17, color: Colors.indigo),
        ),
      ),
    ];
    widgets.addAll(_scopeWidgets(variant));
    final vNotes = variant['notes']?.toString();
    if (vNotes != null && vNotes.trim().isNotEmpty) {
      widgets.add(_sectionHeader('Notes'));
      widgets.add(_notesWidget(vNotes));
    }
    return widgets;
  }

  /// Ingredients, steps and components of a recipe or a variant — the parts of
  /// the schema that both share.
  List<Widget> _scopeWidgets(Map scope, {List<Widget> variantBody = const []}) {
    final widgets = <Widget>[];

    final scopeYield = scope['yield']?.toString();
    if (scope != widget.recipe &&
        scopeYield != null &&
        scopeYield.trim().isNotEmpty) {
      widgets.add(Text(
        scopeYield,
        style: const TextStyle(
            fontStyle: FontStyle.italic, color: Colors.black54),
      ));
    }

    final ingredients = scope['ingredients'];
    if (ingredients is List && ingredients.isNotEmpty) {
      widgets.add(_sectionHeader('Ingredients'));
      widgets.addAll(ingredients.map((ing) => _ingredientWidget(ing)));
      widgets.add(const SizedBox(height: 8));
    }

    final steps = scope['steps'];
    if (steps is List && steps.isNotEmpty) {
      widgets.add(_sectionHeader('Steps'));
      widgets.addAll(_stepWidgets(steps));
      widgets.add(const SizedBox(height: 8));
    }

    final components = scope['components'];
    if (components is List) {
      for (final comp in components) {
        if (comp is! Map) continue;
        // `- variants: here` is a placeholder, not a component: it marks the
        // point in the recipe where the selected variant's body belongs.
        if (comp['variants'] != null && comp['name'] == null) {
          widgets.addAll(variantBody);
          continue;
        }
        widgets.add(const Divider());
        final cname = (comp['name'] ?? '').toString();
        if (cname.isNotEmpty) {
          widgets.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              cname,
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: Colors.indigo),
            ),
          ));
        }
        final cyield = comp['yield']?.toString();
        if (cyield != null && cyield.trim().isNotEmpty) {
          widgets.add(Text(
            cyield,
            style: const TextStyle(
                fontStyle: FontStyle.italic, color: Colors.black54),
          ));
        }
        final cIng = comp['ingredients'];
        final hasCIng = cIng is List && cIng.isNotEmpty;
        if (hasCIng) {
          widgets.addAll(cIng.map((ing) => _ingredientWidget(ing)));
        }
        final cSteps = comp['steps'];
        if (cSteps is List && cSteps.isNotEmpty) {
          if (hasCIng) widgets.add(const SizedBox(height: 4));
          widgets.addAll(_stepWidgets(cSteps));
        }
        final cNotes = comp['notes']?.toString();
        if (cNotes != null && cNotes.trim().isNotEmpty) {
          widgets.add(_notesWidget(cNotes));
        }
      }
    }
    return widgets;
  }

  Widget _sectionHeader(String text) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Text(text,
            style:
                const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      );

  Widget _notesWidget(String notes) {
    final blocks = _reflowNotes(notes);
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.grey[100],
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < blocks.length; i++)
            Padding(
              // A heading belongs to the paragraph under it, so the gap goes
              // above the heading rather than between it and its body.
              padding: EdgeInsets.only(
                  top: i == 0
                      ? 0
                      : blocks[i].heading
                          ? 14
                          : blocks[i - 1].heading
                              ? 2
                              : 10),
              child: _notesBlockWidget(blocks[i]),
            ),
        ],
      ),
    );
  }

  Widget _notesBlockWidget(_NotesBlock block) {
    if (block.preformatted) {
      // Hand-aligned blocks are left exactly as written — no inline markdown,
      // since a bold run would shift the columns they were aligned for — and
      // they scroll sideways rather than re-wrap.
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text(
          block.text,
          style: const TextStyle(
            fontSize: 13,
            height: 1.35,
            color: Colors.black87,
            fontFamily: 'monospace',
          ),
        ),
      );
    }
    const base = TextStyle(fontSize: 13, height: 1.35, color: Colors.black87);
    final style = block.heading
        ? base.copyWith(
            fontSize: 14, fontWeight: FontWeight.bold, color: Colors.black)
        : base;
    return Text.rich(
      TextSpan(style: style, children: _mdSpans(block.text, base)),
    );
  }

  Widget _bullet(InlineSpan content, {double indent = 0}) => Padding(
        padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  '),
            Expanded(
              // Text.rich, not a bare RichText: only Text registers itself with
              // the enclosing SelectionArea, and a raw RichText would leave the
              // step text unselectable while its bullet beside it selected fine.
              child: Text.rich(
                TextSpan(children: [content]),
                style: const TextStyle(
                    color: Colors.black, fontSize: 14, height: 1.3),
              ),
            ),
          ],
        ),
      );

  Widget _ingredientWidget(dynamic ing) {
    if (ing is String) {
      return _bullet(TextSpan(text: ing));
    }
    if (ing is! Map) return const SizedBox.shrink();

    final amount = ingredientAmount(ing, _scale);
    final item = (ing['item'] ?? '').toString();
    final note = ing['note']?.toString();
    final optional = ing['optional'] == true;
    final scalesBy = identical(ing, _scaled.option?.ingredient);

    final spans = <InlineSpan>[];
    if (amount.isNotEmpty) {
      spans.add(TextSpan(
        text: '$amount ',
        style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue[800]),
      ));
    }
    spans.add(TextSpan(text: item));
    if (optional) {
      spans.add(const TextSpan(
        text: ' (optional)',
        style: TextStyle(color: Colors.black45, fontStyle: FontStyle.italic),
      ));
    }
    if (note != null && note.trim().isNotEmpty) {
      spans.add(TextSpan(
        text: ' — $note',
        style:
            const TextStyle(color: Colors.black54, fontStyle: FontStyle.italic),
      ));
    }
    if (scalesBy) {
      spans.add(const TextSpan(
        text: '  ⚖',
        style: TextStyle(color: Colors.blue),
      ));
    }
    return _bullet(TextSpan(children: spans));
  }

  List<Widget> _stepWidgets(List steps) {
    final widgets = <Widget>[];
    for (final s in steps) {
      if (s is String) {
        widgets.add(_bullet(TextSpan(text: s)));
      } else if (s is Map) {
        final t = stepTMinus(s);
        widgets.add(_bullet(TextSpan(children: [
          if (t != null) _tMinusChip(t),
          TextSpan(text: (s['step'] ?? '').toString()),
        ])));
        final subs = s['substeps'];
        if (subs is List) {
          for (final sub in subs) {
            widgets.add(_bullet(TextSpan(text: sub.toString()), indent: 22));
          }
        }
      }
    }
    return widgets;
  }
}

/// Raw-YAML editor with debounced autosave. Edits persist as you type (after a
/// short pause) and are flushed on close, so tapping away never loses progress.
class RecipeEditDialog extends StatefulWidget {
  const RecipeEditDialog({
    super.key,
    required this.recipeId,
    required this.initialContent,
    required this.onSave,
  });

  final String recipeId;
  final String initialContent;
  final Future<bool> Function(String content) onSave;

  @override
  State<RecipeEditDialog> createState() => _RecipeEditDialogState();
}

class _RecipeEditDialogState extends State<RecipeEditDialog> {
  late final TextEditingController _controller;
  Timer? _debounce;
  String _lastSaved = '';
  String _status = '';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialContent);
    _lastSaved = widget.initialContent;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    // Flush any unsaved edits on close (covers tap-away / back button).
    if (_controller.text != _lastSaved) {
      widget.onSave(_controller.text);
    }
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    setState(() => _status = 'unsaved');
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), _flush);
  }

  Future<void> _flush() async {
    final text = _controller.text;
    if (text == _lastSaved) return;
    if (mounted) setState(() => _status = 'saving…');
    final ok = await widget.onSave(text);
    _lastSaved = text;
    if (mounted) setState(() => _status = ok ? 'saved ✓' : 'save failed');
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text('Edit: ${widget.recipeId}')),
          Text(
            _status,
            style: TextStyle(
              fontSize: 12,
              color: _status == 'save failed' ? Colors.red : Colors.black54,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.6,
          maxWidth: 600,
        ),
        child: SizedBox(
          width: 600,
          child: TextField(
            controller: _controller,
            maxLines: null,
            expands: true,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: const InputDecoration(border: OutlineInputBorder()),
            onChanged: _onChanged,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            _debounce?.cancel();
            await _flush();
            if (mounted) Navigator.pop(context);
          },
          child: const Text('done'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Selecting several recipes: one ingredient list and one timeline for a meal
// ---------------------------------------------------------------------------

/// A fetched recipe: its title, its parsed YAML (null when it didn't parse
/// into a mapping), and the raw text for the editor.
class LoadedRecipe {
  const LoadedRecipe(
      {required this.title, required this.recipe, required this.raw});

  final String title;
  final Map<String, dynamic>? recipe;
  final String raw;
}

/// The recipes picked on the recipes page (a dinner's worth, say), and the
/// variant and scale last used for each recipe, selected or not (so a recipe
/// resumes where it was left, until it's reset). Lives above the pages so it
/// survives switching between them, and [toJson]/[restore] let [StateSync] keep
/// it across reloads.
class RecipeSelection extends ChangeNotifier {
  RecipeSelection({required this.load});

  final Future<LoadedRecipe?> Function(String path) load;
  final List<String> paths = [];
  final Map<String, RecipeSettings> settings = {};
  final Map<String, LoadedRecipe> loaded = {};

  /// Steps ticked off on the timeline, as [_stepKey]s.
  final Set<String> done = {};

  /// When to serve, as minutes after midnight.
  int? serveAt;

  bool contains(String path) => paths.contains(path);

  static String _stepKey(String path, RecipeStep step) =>
      '$path\n${step.section}\n${step.text}';

  bool isDone(String path, RecipeStep step) =>
      done.contains(_stepKey(path, step));

  void toggleDone(String path, RecipeStep step) {
    final key = _stepKey(path, step);
    if (!done.remove(key)) done.add(key);
    notifyListeners();
  }

  void clearDone() {
    done.clear();
    notifyListeners();
  }

  void setServeAt(int? minutes) {
    serveAt = minutes;
    notifyListeners();
  }

  void toggle(String path, [LoadedRecipe? known]) {
    if (paths.remove(path)) {
      done.removeWhere((k) => k.startsWith('$path\n'));
    } else {
      paths.add(path);
      if (known != null) {
        loaded[path] = known;
      } else {
        _fetch(path);
      }
    }
    notifyListeners();
  }

  void clear() {
    for (final p in paths) {
      settings.remove(p);
    }
    paths.clear();
    done.clear();
    serveAt = null;
    notifyListeners();
  }

  /// Remember [s] for [path], or forget it when it's just the recipe as written.
  void setSettings(String path, RecipeSettings s) {
    if (s.isDefault) {
      settings.remove(path);
    } else {
      settings[path] = s;
    }
    notifyListeners();
  }

  Map<String, dynamic> toJson() => {
        'paths': paths,
        'settings': {for (final e in settings.entries) e.key: e.value.toJson()},
        'done': done.toList(),
        if (serveAt != null) 'serveAt': serveAt,
      };

  /// Replace the selection with one saved by [toJson], fetching its recipes.
  /// Anything malformed is skipped.
  void restore(Map json) {
    final saved = json['paths'];
    final savedSettings = json['settings'];
    final savedDone = json['done'];
    paths
      ..clear()
      ..addAll([if (saved is List) ...saved.whereType<String>()]);
    settings.clear();
    if (savedSettings is Map) {
      for (final e in savedSettings.entries) {
        if (e.key is String && e.value is Map) {
          settings[e.key] = RecipeSettings.fromJson(e.value);
        }
      }
    }
    done
      ..clear()
      ..addAll([if (savedDone is List) ...savedDone.whereType<String>()]);
    serveAt = json['serveAt'] is int ? json['serveAt'] : null;
    notifyListeners();
    for (final p in paths) {
      _fetch(p);
    }
  }

  void remember(String path, LoadedRecipe r) {
    loaded[path] = r;
    notifyListeners();
  }

  /// Re-fetch every selected recipe, in case it's been edited since.
  Future<void> refresh() => Future.wait([for (final p in paths) _fetch(p)]);

  Future<void> _fetch(String path) async {
    final r = await load(path);
    if (r != null && contains(path)) remember(path, r);
  }

  String titleOf(String path) =>
      loaded[path]?.recipe?['name']?.toString() ??
      path.split('/').last.replaceAll('-', ' ');

  ScaledRecipe? scaledOf(String path) {
    final r = loaded[path]?.recipe;
    return r == null
        ? null
        : ScaledRecipe(r, settings[path] ?? const RecipeSettings());
  }
}

/// Keeps [RecipeSelection] on the API (`/state`), so it survives reloads and is
/// the same on every device. Saves are debounced; if the API can't be reached it
/// carries on in memory.
class StateSync {
  StateSync(this.selection) {
    selection.addListener(_changed);
  }

  final RecipeSelection selection;
  Timer? _timer;

  // Nothing is saved until the saved state has been tried, or a slow load
  // would be overwritten by the empty selection.
  bool _ready = false;

  Future<void> load() async {
    try {
      final response = await http.get(Uri.parse('$apiBase/state'));
      if (response.statusCode == 200) {
        final state = json.decode(response.body);
        final saved = state is Map ? state['selection'] : null;
        if (saved is Map) selection.restore(saved);
      }
    } catch (e) {
      print('Could not load saved state: $e');
    }
    _ready = true;
  }

  void _changed() {
    if (!_ready) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), _save);
  }

  Future<void> _save() async {
    try {
      await http.put(
        Uri.parse('$apiBase/state'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'selection': selection.toJson()}),
      );
    } catch (e) {
      print('Could not save state: $e');
    }
  }

  void dispose() {
    _timer?.cancel();
    selection.removeListener(_changed);
  }
}

Color _selectionColor(int i) => _kCategoryPalette[i % _kCategoryPalette.length];

/// The selected recipes together: how each is scaled, one ingredient list for
/// all of them, and all their steps on one timeline.
class RecipeSelectionDialog extends StatefulWidget {
  const RecipeSelectionDialog(
      {super.key, required this.selection, required this.onOpen});

  final RecipeSelection selection;
  final void Function(String path) onOpen;

  @override
  State<RecipeSelectionDialog> createState() => _RecipeSelectionDialogState();
}

class _RecipeSelectionDialogState extends State<RecipeSelectionDialog> {
  bool _copied = false;
  Timer? _copiedTimer;

  RecipeSelection get _sel => widget.selection;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return ListenableBuilder(
      listenable: _sel,
      builder: (context, _) => DefaultTabController(
        length: 3,
        child: AlertDialog(
          title: Text(_sel.paths.length == 1
              ? '1 recipe'
              : '${_sel.paths.length} recipes'),
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          content: SizedBox(
            width: min(media.size.width - 80, 1100.0),
            height: media.size.height * 0.7,
            child: Column(
              children: [
                const TabBar(
                  labelPadding: EdgeInsets.symmetric(horizontal: 4),
                  tabs: [
                    Tab(text: 'Recipes'),
                    Tab(text: 'Ingredients'),
                    Tab(text: 'Timeline'),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: TabBarView(children: [
                    _recipesTab(),
                    _ingredientsTab(),
                    _timelineTab(),
                  ]),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('close')),
          ],
        ),
      ),
    );
  }

  Widget _recipesTab() {
    if (_sel.paths.isEmpty) return const Center(child: Text('nothing selected'));
    return ListView(
      children: [
        for (var i = 0; i < _sel.paths.length; i++)
          _SelectedRecipeTile(
            key: ValueKey(_sel.paths[i]),
            selection: _sel,
            path: _sel.paths[i],
            color: _selectionColor(i),
            onOpen: widget.onOpen,
          ),
      ],
    );
  }

  List<ScaledRecipe> get _scaled =>
      [for (final p in _sel.paths) _sel.scaledOf(p)]
          .whereType<ScaledRecipe>()
          .toList();

  /// Selected recipes that aren't in the lists, because they haven't loaded or
  /// didn't parse.
  Widget? _missing() {
    final missing = [
      for (final p in _sel.paths)
        if (_sel.scaledOf(p) == null) _sel.titleOf(p)
    ];
    if (missing.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text('not included (loading or unreadable): ${missing.join(', ')}',
          style: const TextStyle(fontSize: 12, color: Colors.black54)),
    );
  }

  Widget _ingredientsTab() {
    final lines = ingredientLines(_scaled);
    final missing = _missing();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('${lines.length} items',
                  style: const TextStyle(color: Colors.black54)),
            ),
            FilledButton.tonalIcon(
              icon: Icon(_copied ? Icons.check : Icons.content_copy, size: 18),
              label: Text(_copied ? 'copied' : 'copy'),
              onPressed: lines.isEmpty ? null : () => _copy(lines.join('\n')),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (missing != null) missing,
        Expanded(
          child: SingleChildScrollView(
            child: SelectableText(lines.join('\n'),
                style: const TextStyle(fontSize: 14, height: 1.4)),
          ),
        ),
      ],
    );
  }

  Future<void> _copy(String text) async {
    final ok = await _copyText(context, text);
    if (!ok || !mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _pickServeTime() async {
    final at = _sel.serveAt;
    final t = await showTimePicker(
      context: context,
      initialTime: at == null
          ? const TimeOfDay(hour: 19, minute: 0)
          : TimeOfDay(hour: at ~/ 60, minute: at % 60),
    );
    if (t != null && mounted) _sel.setServeAt(t.hour * 60 + t.minute);
  }

  Widget _timelineTab() {
    final paths = [
      for (final p in _sel.paths)
        if (_sel.scaledOf(p) != null) p
    ];
    final timeline =
        buildTimeline([for (final p in paths) _sel.scaledOf(p)!.steps]);
    final serveAt = _sel.serveAt;
    final missing = _missing();

    Widget row(TimelineEntry e) {
      final t = e.step.tMinus;
      final path = paths[e.recipe];
      final i = _sel.paths.indexOf(path);
      final done = _sel.isDone(path, e.step);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: done,
              visualDensity: VisualDensity.compact,
              onChanged: (_) => _sel.toggleDone(path, e.step),
            ),
            SizedBox(
              width: 72,
              child: t == null
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(formatTMinus(t),
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.bold)),
                        if (serveAt != null)
                          Text(clockAt(serveAt, t),
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.black54)),
                      ],
                    ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(TextSpan(children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: _selectionColor(i).withAlpha(70),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(_sel.titleOf(paths[e.recipe]),
                            style: const TextStyle(fontSize: 11)),
                      ),
                    ),
                    TextSpan(
                        text: e.step.text,
                        style: done
                            ? const TextStyle(
                                color: Colors.black38,
                                decoration: TextDecoration.lineThrough)
                            : null),
                  ])),
                  for (final sub in e.step.substeps)
                    Padding(
                      padding: const EdgeInsets.only(left: 16, top: 2),
                      child: Text('•  $sub',
                          style: const TextStyle(
                              fontSize: 13, color: Colors.black87)),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            TextButton.icon(
              icon: const Icon(Icons.schedule, size: 18),
              label: Text(serveAt == null
                  ? 'set serving time'
                  : 'serving at ${clockAt(serveAt, 0)}'),
              onPressed: _pickServeTime,
            ),
            if (serveAt != null)
              IconButton(
                icon: const Icon(Icons.clear, size: 18),
                tooltip: 'clear serving time',
                onPressed: () => _sel.setServeAt(null),
              ),
            const Spacer(),
            if (_sel.done.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.restart_alt, size: 18),
                label: Text('untick ${_sel.done.length} done'),
                onPressed: _sel.clearDone,
              ),
          ],
        ),
        if (missing != null) missing,
        Expanded(
          child: SelectionArea(
            child: ListView(
              children: [
                ...timeline.timed.map(row),
                if (timeline.untimed.isNotEmpty) ...[
                  if (timeline.timed.isNotEmpty) const Divider(),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('no timings yet',
                        style: TextStyle(
                            fontStyle: FontStyle.italic, color: Colors.black54)),
                  ),
                  ...timeline.untimed.map(row),
                ],
                if (timeline.timed.isEmpty && timeline.untimed.isEmpty)
                  const Text('no steps'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One selected recipe in the selection dialog, with its variant and scale.
class _SelectedRecipeTile extends StatefulWidget {
  const _SelectedRecipeTile({
    super.key,
    required this.selection,
    required this.path,
    required this.color,
    required this.onOpen,
  });

  final RecipeSelection selection;
  final String path;
  final Color color;
  final void Function(String path) onOpen;

  @override
  State<_SelectedRecipeTile> createState() => _SelectedRecipeTileState();
}

class _SelectedRecipeTileState extends State<_SelectedRecipeTile> {
  final _amount = TextEditingController();

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_SelectedRecipeTile old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// Follow changes made elsewhere, e.g. in the recipe's own view. While
  /// typing, the resolved amount is exactly what was typed, so this is a no-op.
  void _sync() {
    final scaled = widget.selection.scaledOf(widget.path);
    if (scaled != null && _amount.text != scaled.amount) {
      _amount.text = scaled.amount;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _set(ScaledRecipe next) =>
      widget.selection.setSettings(widget.path, next.savedSettings);

  @override
  Widget build(BuildContext context) {
    final sel = widget.selection;
    final scaled = sel.scaledOf(widget.path);
    final loaded = sel.loaded[widget.path];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration:
                      BoxDecoration(color: widget.color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(sel.titleOf(widget.path),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                IconButton(
                  icon: const Icon(Icons.open_in_new, size: 20),
                  tooltip: 'open recipe',
                  onPressed: () => widget.onOpen(widget.path),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'remove from selection',
                  onPressed: () => sel.toggle(widget.path),
                ),
              ],
            ),
            if (scaled == null)
              Text(loaded == null ? 'loading…' : "couldn't read this recipe",
                  style: const TextStyle(color: Colors.black54)),
            if (scaled != null && scaled.variants.length > 1)
              DropdownButton<int>(
                isExpanded: true,
                isDense: true,
                value: scaled.variantIndex,
                items: [
                  for (var i = 0; i < scaled.variants.length; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(variantName(scaled.variants[i], i),
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (i) => _set(scaled.withVariant(i!)),
              ),
            if (scaled != null && scaled.option != null) ...[
              const SizedBox(height: 8),
              _ScaleField(scaled: scaled, controller: _amount, onChanged: _set),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recipes browser: grouped/searchable list  <->  reference/ingredient graph
// ---------------------------------------------------------------------------

const List<Color> _kCategoryPalette = [
  Color(0xFFE57373), Color(0xFF64B5F6), Color(0xFF81C784), Color(0xFFFFB74D),
  Color(0xFFBA68C8), Color(0xFF4DB6AC), Color(0xFFA1887F), Color(0xFF90A4AE),
  Color(0xFFF06292), Color(0xFF7986CB), Color(0xFFAED581), Color(0xFFFFD54F),
  Color(0xFF4FC3F7), Color(0xFFFF8A65), Color(0xFF9575CD), Color(0xFF4DD0E1),
  Color(0xFFDCE775), Color(0xFFFFB300), Color(0xFF26A69A),
];

Color _categoryColor(String category, List<String> categories) {
  final i = categories.indexOf(category);
  if (i < 0) return Colors.grey;
  return _kCategoryPalette[i % _kCategoryPalette.length];
}

enum _RecipeView { list, graph }

/// The Recipes page: a List ⇄ Graph toggle over the recipe index.
class RecipesPage extends StatefulWidget {
  const RecipesPage({
    super.key,
    required this.index,
    required this.fallbackPaths,
    required this.onOpen,
    required this.selection,
  });

  final List<Map<String, dynamic>> index;
  final List<String> fallbackPaths;
  final void Function(String path) onOpen;
  final RecipeSelection selection;

  @override
  State<RecipesPage> createState() => _RecipesPageState();
}

class _RecipesPageState extends State<RecipesPage> {
  _RecipeView _view = _RecipeView.list;
  String _query = '';
  bool _scalableOnly = false;

  /// Tapping a recipe ticks it rather than opening it.
  bool _selecting = false;
  final Set<String> _expandedCats = {};
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Rich index when available, else minimal entries built from plain paths.
  List<Map<String, dynamic>> get _entries {
    if (widget.index.isNotEmpty) return widget.index;
    return widget.fallbackPaths
        .map((p) => <String, dynamic>{
              'path': p,
              'category': p.contains('/') ? p.split('/').first : '',
              'name': p.split('/').last.replaceAll('-', ' '),
              'hasBasis': false,
              'ingredients': const <String>[],
              'refs': const <String>[],
            })
        .toList();
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: widget.selection, builder: _build);

  void _openSelection() {
    widget.selection.refresh();
    showDialog(
      context: context,
      builder: (context) => RecipeSelectionDialog(
          selection: widget.selection, onOpen: widget.onOpen),
    );
  }

  Widget _selectionBar() {
    final sel = widget.selection;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        color: Colors.indigo[50],
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _openSelection,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              children: [
                const Icon(Icons.restaurant, size: 20, color: Colors.indigo),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${sel.paths.length} selected · '
                    '${sel.paths.map(sel.titleOf).join(', ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(onPressed: sel.clear, child: const Text('clear')),
                FilledButton.tonal(
                    onPressed: _openSelection, child: const Text('open')),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _build(BuildContext context, Widget? _) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recipes'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: SegmentedButton<_RecipeView>(
              segments: const [
                ButtonSegment(
                    value: _RecipeView.list,
                    icon: Icon(Icons.list),
                    label: Text('List')),
                ButtonSegment(
                    value: _RecipeView.graph,
                    icon: Icon(Icons.hub),
                    label: Text('Graph')),
              ],
              selected: {_view},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _view = s.first),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (widget.selection.paths.isNotEmpty) _selectionBar(),
          Expanded(
            child: entries.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : (_view == _RecipeView.list
                    ? _buildList(entries)
                    : RecipeGraphView(index: entries, onOpen: widget.onOpen)),
          ),
        ],
      ),
    );
  }

  Widget _buildList(List<Map<String, dynamic>> entries) {
    final q = _query.toLowerCase().trim();
    bool matches(Map<String, dynamic> r) {
      if (_scalableOnly && r['hasBasis'] != true) return false;
      if (q.isEmpty) return true;
      final hay = StringBuffer()
        ..write((r['path'] ?? '').toString().toLowerCase())
        ..write(' ')
        ..write((r['name'] ?? '').toString().toLowerCase());
      for (final i in (r['ingredients'] as List? ?? const [])) {
        hay
          ..write(' ')
          ..write(i.toString().toLowerCase());
      }
      return hay.toString().contains(q);
    }

    final filtered = entries.where(matches).toList();
    final byCat = <String, List<Map<String, dynamic>>>{};
    for (final r in filtered) {
      final c = (r['category'] ?? '').toString();
      byCat.putIfAbsent(c.isEmpty ? 'other' : c, () => []).add(r);
    }
    final cats = byCat.keys.toList()..sort();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'search name or ingredient…',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              border: const OutlineInputBorder(),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              FilterChip(
                label: const Text('⚖ scalable'),
                selected: _scalableOnly,
                onSelected: (v) => setState(() => _scalableOnly = v),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('select'),
                tooltip: 'tick recipes to cook together',
                selected: _selecting,
                onSelected: (v) => setState(() => _selecting = v),
              ),
              const Spacer(),
              Builder(builder: (context) {
                final allExpanded =
                    cats.isNotEmpty && _expandedCats.containsAll(cats);
                return TextButton.icon(
                  icon: Icon(
                      allExpanded ? Icons.unfold_less : Icons.unfold_more,
                      size: 18),
                  label: Text(allExpanded ? 'collapse all' : 'expand all'),
                  onPressed: cats.isEmpty
                      ? null
                      : () => setState(() {
                            if (allExpanded) {
                              _expandedCats.removeAll(cats);
                            } else {
                              _expandedCats.addAll(cats);
                            }
                          }),
                );
              }),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('no matches'))
              : ListView(
                  children: [
                    for (final c in cats) ...[
                      _categoryHeader(c, byCat[c]!.length,
                          q.isNotEmpty || _expandedCats.contains(c)),
                      if (q.isNotEmpty || _expandedCats.contains(c))
                        for (final r in byCat[c]!) _recipeTile(r),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _recipeTile(Map<String, dynamic> r) {
    final path = (r['path']).toString();
    final sel = widget.selection;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.only(left: _selecting ? 16 : 32, right: 16),
      leading: _selecting
          ? Checkbox(
              value: sel.contains(path), onChanged: (_) => sel.toggle(path))
          : null,
      title: Text(_displayLabel(r)),
      selected: sel.contains(path),
      trailing: r['hasBasis'] == true
          ? const Text('⚖', style: TextStyle(color: Colors.blue))
          : null,
      onTap: _selecting ? () => sel.toggle(path) : () => widget.onOpen(path),
      // A long press starts selecting from that recipe.
      onLongPress: () {
        setState(() => _selecting = true);
        sel.toggle(path);
      },
    );
  }

  Widget _categoryHeader(String category, int count, bool expanded) {
    return InkWell(
      onTap: () => setState(() {
        if (_expandedCats.contains(category)) {
          _expandedCats.remove(category);
        } else {
          _expandedCats.add(category);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(expanded ? Icons.expand_more : Icons.chevron_right, size: 20),
            const SizedBox(width: 8),
            Text('$category  ($count)',
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  String _displayLabel(Map<String, dynamic> r) {
    final path = (r['path'] ?? '').toString();
    final cat = (r['category'] ?? '').toString();
    if (cat.isNotEmpty && path.startsWith('$cat/')) {
      return path.substring(cat.length + 1);
    }
    return path;
  }
}

/// Force-directed graph of recipes. Nodes are coloured by category; edges are
/// explicit cross-references (strong) plus shared distinctive ingredients
/// (weak). Pan/zoom via InteractiveViewer; tap a node to open the recipe.
class RecipeGraphView extends StatefulWidget {
  const RecipeGraphView({super.key, required this.index, required this.onOpen});

  final List<Map<String, dynamic>> index;
  final void Function(String path) onOpen;

  @override
  State<RecipeGraphView> createState() => _RecipeGraphViewState();
}

class _RecipeGraphViewState extends State<RecipeGraphView> {
  double _w = 1000;
  double _h = 1000;

  List<_GNode> _nodes = [];
  List<_GEdge> _edges = [];
  List<String> _categories = [];
  List<_ClusterLabel> _labels = [];

  final TransformationController _tc = TransformationController();
  bool _fitted = false;
  bool _showSimilarity = false;

  @override
  void initState() {
    super.initState();
    _layout();
  }

  @override
  void didUpdateWidget(RecipeGraphView old) {
    super.didUpdateWidget(old);
    if (old.index.length != widget.index.length) {
      _fitted = false;
      _layout();
    }
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  void _layout() {
    final entries = widget.index;
    final n = entries.length;
    _categories = entries
        .map((e) => (e['category'] ?? '').toString())
        .toSet()
        .toList()
      ..sort();

    final idxOf = <String, int>{};
    for (var i = 0; i < n; i++) {
      idxOf[(entries[i]['path']).toString()] = i;
    }

    final edgeKeys = <String>{};
    final edges = <_GEdge>[];
    void addEdge(int a, int b, bool strong) {
      if (a == b) return;
      final key = a < b ? '$a-$b' : '$b-$a';
      if (edgeKeys.add(key)) edges.add(_GEdge(a, b, strong));
    }

    // Strong edges: explicit `uses:` sub-recipe links (curated in the YAML).
    for (var i = 0; i < n; i++) {
      for (final r in (entries[i]['uses'] as List? ?? const [])) {
        final j = idxOf[r.toString()];
        if (j != null) addEdge(i, j, true);
      }
    }

    // Weak edges (optional overlay): pairs sharing >=3 distinctive ingredients
    // (doc-frequency in 2..8). Off by default — toggled by the user.
    if (_showSimilarity) {
      final df = <String, int>{};
      for (final e in entries) {
        for (final i in (e['ingredients'] as List? ?? const [])) {
          df[i.toString()] = (df[i.toString()] ?? 0) + 1;
        }
      }
      final inverted = <String, List<int>>{};
      for (var i = 0; i < n; i++) {
        for (final ing in (entries[i]['ingredients'] as List? ?? const [])) {
          final c = df[ing.toString()] ?? 0;
          if (c >= 2 && c <= 8) {
            inverted.putIfAbsent(ing.toString(), () => []).add(i);
          }
        }
      }
      final shared = <String, int>{};
      for (final members in inverted.values) {
        for (var x = 0; x < members.length; x++) {
          for (var y = x + 1; y < members.length; y++) {
            final a = members[x], b = members[y];
            final key = a < b ? '$a-$b' : '$b-$a';
            shared[key] = (shared[key] ?? 0) + 1;
          }
        }
      }
      shared.forEach((key, count) {
        if (count >= 3) {
          final parts = key.split('-');
          addEdge(int.parse(parts[0]), int.parse(parts[1]), false);
        }
      });
    }

    // --- positions: pack each category into its own disk, clusters on a grid
    final byCat = <String, List<int>>{};
    for (var i = 0; i < n; i++) {
      byCat
          .putIfAbsent((entries[i]['category'] ?? '').toString(), () => [])
          .add(i);
    }

    const baseR = 30.0; // cluster radius scales with sqrt(member count)
    const gap = 130.0; // space between cluster bounding circles
    final radius = <String, double>{};
    double maxR = 1;
    for (final c in _categories) {
      final r = baseR * sqrt((byCat[c]?.length ?? 1).toDouble());
      radius[c] = r;
      maxR = max(maxR, r);
    }

    final cols = max(1, sqrt(_categories.length).ceil());
    final rows = max(1, (_categories.length / cols).ceil());
    final cell = 2 * maxR + gap;
    _w = cols * cell;
    _h = rows * cell;

    final nodes = List.generate(n, (i) {
      return _GNode(
        path: (entries[i]['path']).toString(),
        label: (entries[i]['path'])
            .toString()
            .split('/')
            .last
            .replaceAll('-', ' '),
        category: (entries[i]['category'] ?? '').toString(),
        x: 0,
        y: 0,
      );
    });

    // Phyllotaxis (sunflower) packing gives an even disk of nodes per cluster.
    final golden = pi * (3 - sqrt(5));
    final labels = <_ClusterLabel>[];
    for (var ci = 0; ci < _categories.length; ci++) {
      final c = _categories[ci];
      final members = byCat[c] ?? const [];
      final cx = (ci % cols) * cell + cell / 2;
      final cy = (ci ~/ cols) * cell + cell / 2;
      final r = radius[c] ?? baseR;
      labels.add(_ClusterLabel(
        text: c.isEmpty ? 'other' : c,
        x: cx,
        y: cy - r - 22,
        color: _categoryColor(c, _categories),
      ));
      for (var k = 0; k < members.length; k++) {
        final nr =
            members.length <= 1 ? 0.0 : r * sqrt((k + 0.5) / members.length);
        final ang = k * golden;
        nodes[members[k]].x = cx + nr * cos(ang);
        nodes[members[k]].y = cy + nr * sin(ang);
      }
    }

    _nodes = nodes;
    _edges = edges;
    _labels = labels;
  }

  /// On first layout, fit the whole graph to the viewport.
  void _maybeFit(BoxConstraints c) {
    if (_fitted || _w <= 0 || !c.maxWidth.isFinite || !c.maxHeight.isFinite) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _fitted) return;
      final s = min(c.maxWidth / _w, c.maxHeight / _h) * 0.92;
      _tc.value = Matrix4.identity()
        ..translate((c.maxWidth - _w * s) / 2, (c.maxHeight - _h * s) / 2)
        ..scale(s, s, 1.0);
      _fitted = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        LayoutBuilder(builder: (context, constraints) {
          _maybeFit(constraints);
          return InteractiveViewer(
            transformationController: _tc,
            constrained: false,
            minScale: 0.05,
            maxScale: 4,
            boundaryMargin: const EdgeInsets.all(400),
            child: SizedBox(
              width: _w,
              height: _h,
              child: Stack(
                children: [
                  CustomPaint(
                    size: Size(_w, _h),
                    painter: _GraphEdgePainter(_nodes, _edges),
                  ),
                  for (final label in _labels)
                    Positioned(
                      left: label.x - 60,
                      top: label.y,
                      width: 120,
                      child: Text(
                        label.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: label.color,
                        ),
                      ),
                    ),
                  for (final node in _nodes)
                    Positioned(
                      left: node.x - 6,
                      top: node.y - 6,
                      child: GestureDetector(
                        onTap: () => widget.onOpen(node.path),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color:
                                    _categoryColor(node.category, _categories),
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: Colors.white, width: 1),
                              ),
                            ),
                            Text(node.label,
                                style: const TextStyle(fontSize: 7)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
        Positioned(
          left: 8,
          top: 8,
          child: Card(
            color: Colors.white.withOpacity(0.85),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final c in _categories)
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                          width: 8,
                          height: 8,
                          color: _categoryColor(c, _categories)),
                      const SizedBox(width: 4),
                      Text(c.isEmpty ? 'other' : c,
                          style: const TextStyle(fontSize: 9)),
                    ]),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          right: 8,
          top: 8,
          child: FilterChip(
            backgroundColor: Colors.white.withOpacity(0.85),
            label: const Text('ingredient links',
                style: TextStyle(fontSize: 11)),
            selected: _showSimilarity,
            onSelected: (v) => setState(() {
              _showSimilarity = v;
              _layout();
            }),
          ),
        ),
      ],
    );
  }
}

class _GNode {
  _GNode({
    required this.path,
    required this.label,
    required this.category,
    required this.x,
    required this.y,
  });

  final String path;
  final String label;
  final String category;
  double x;
  double y;
}

class _GEdge {
  _GEdge(this.a, this.b, this.strong);
  final int a;
  final int b;
  final bool strong;
}

class _ClusterLabel {
  _ClusterLabel({
    required this.text,
    required this.x,
    required this.y,
    required this.color,
  });

  final String text;
  final double x;
  final double y;
  final Color color;
}

class _GraphEdgePainter extends CustomPainter {
  _GraphEdgePainter(this.nodes, this.edges);

  final List<_GNode> nodes;
  final List<_GEdge> edges;

  @override
  void paint(Canvas canvas, Size size) {
    final weak = Paint()
      ..color = Colors.grey.withOpacity(0.25)
      ..strokeWidth = 0.6;
    final strong = Paint()
      ..color = Colors.blueGrey.withOpacity(0.6)
      ..strokeWidth = 1.4;
    for (final e in edges) {
      final a = nodes[e.a], b = nodes[e.b];
      canvas.drawLine(
          Offset(a.x, a.y), Offset(b.x, b.y), e.strong ? strong : weak);
    }
  }

  @override
  bool shouldRepaint(_GraphEdgePainter old) =>
      old.nodes != nodes || old.edges != edges;
}
