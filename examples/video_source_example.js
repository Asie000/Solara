Solara.registerSource({
  key: "example-video",
  name: "Example Video Source",
  version: "1.0.0",
  explore: [
    { id: "latest", title: "Latest", type: "feed", aspectRatio: "16:9" }
  ],
  categories: [
    {
      id: "catalog",
      title: "Catalog",
      mode: "filter",
      aspectRatio: "2:3",
      isDynamic: true
    }
  ],

  async getCategories(categoryId) {
    return [
      {
        key: "type",
        label: "Type",
        defaultValue: "all",
        options: [
          { value: "all", label: "All" },
          { value: "movie", label: "Movie" }
        ]
      }
    ];
  },

  async getExplore(request) {
    const response = await Host.http("https://example.com/api/videos");
    const data = response.status === 200 ? JSON.parse(response.body) : [];
    return {
      items: data.map((item) => ({
        videoId: String(item.id),
        title: item.title,
        coverUrl: item.cover,
        aspectRatio: "16:9",
        author: item.author
      })),
      hasMore: false
    };
  },

  async getSchedule(request) {
    return { 1: [], 2: [], 3: [], 4: [], 5: [], 6: [], 7: [] };
  },

  async getCategory(request) {
    return {
      items: [
        {
          videoId: "demo-" + (request.filters.type || "all"),
          title: "Demo Video",
          coverUrl: "",
          aspectRatio: "2:3"
        }
      ],
      hasMore: false
    };
  },

  async search(request) {
    const url = "https://example.com/search?q=" + encodeURIComponent(request.keyword);
    const response = await Host.http(url);
    const doc = Host.html(response.body);
    return {
      items: doc.querySelectorAll(".video-card").map((card) => ({
        videoId: card.attr("data-id"),
        title: card.querySelector(".title").text,
        coverUrl: card.querySelector("img")?.attr("src") || ""
      })),
      hasMore: false
    };
  },

  async getDetail(videoId) {
    return {
      title: "Demo " + videoId,
      description: "Example detail response",
      baseUrl: "https://example.com/",
      playLines: [
        {
          name: "Main",
          episodes: [{ name: "Episode 1", url: "/media/demo.mp4" }]
        }
      ]
    };
  }
});
