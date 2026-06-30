defmodule EcommerceScrapper do
  @moduledoc """
  A simple, concurrent Amazon.in web scraper.
  """

  require Logger

  @default_headers [
    {"user-agent",
     "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"},
    {"accept",
     "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8"},
    {"accept-language", "en-US,en;q=0.9"},
    {"device-memory", "8"}
  ]

  @csv_headers ["Query", "Title", "Price (INR)", "Rating", "Reviews Count", "Product Link"]

  @doc """
  Scrapes search results for the given query or list of queries from Amazon.in
  and saves them to the specified CSV output path.

  Options:
  - `:max_concurrency` - Number of concurrent queries to fetch (default: 2)
  - `:timeout` - Request/Task timeout in milliseconds (default: 15_000)

  ## Examples

      EcommerceScrapper.scrape("laptops", "laptops.csv")
      EcommerceScrapper.scrape(["laptops", "smartphones"], "products.csv")

  """
  def scrape(queries, output_path \\ "products.csv", opts \\ [])
      when is_binary(queries) or is_list(queries) do
    queries = List.wrap(queries)
    max_concurrency = Keyword.get(opts, :max_concurrency, 2)
    timeout = Keyword.get(opts, :timeout, 15_000)

    Logger.info("Starting scrape for #{length(queries)} query/queries...")

    products =
      queries
      |> Task.async_stream(
        fn query ->
          scrape_query(query)
        end, max_concurrency: max_concurrency, timeout: timeout, on_timeout: :kill_task)
      |> Enum.flat_map(fn
        {:ok, {:ok, list}} ->
          list

        {:ok, {:error, reason}} ->
          Logger.error("Failed to scrape: #{inspect(reason)}")
          []

        {:error, reason} ->
          Logger.error("Task crashed: #{inspect(reason)}")
          []
      end)

    Logger.info("Scraped #{length(products)} products. Writing to #{output_path}...")

    case write_to_csv(products, output_path) do
      :ok ->
        Logger.info("Successfully saved data to #{output_path}")
        {:ok, products}

      {:error, reason} ->
        Logger.error("Failed to write CSV: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp scrape_query(query) do
    url = "https://www.amazon.in/s"
    Logger.info("Fetching search page for query: #{inspect(query)}")

    case Req.get(url, params: [k: query], headers: @default_headers) do
      {:ok, %{status: 200, body: body}} ->
        if String.contains?(body, "captcha") or String.contains?(body, "Robot Check") do
          Logger.warning("Detected robot check/CAPTCHA page for query: #{inspect(query)}")
          {:error, :captcha_detected}
        else
          {:ok, parse_products(body, query)}
        end

      {:ok, response} ->
        Logger.warning("Received status #{response.status} for query: #{inspect(query)}")
        {:error, {:http_status, response.status}}

      {:error, exception} ->
        Logger.error("Network error for query #{inspect(query)}: #{inspect(exception)}")
        {:error, exception}
    end
  end

  defp parse_products(html_body, query) do
    case Floki.parse_document(html_body) do
      {:ok, document} ->
        document
        |> Floki.find("[data-component-type=\"s-search-result\"]")
        |> Enum.map(fn item ->
          title =
            item
            |> Floki.find("h2")
            |> Floki.text()
            |> String.trim()

          price =
            item
            |> Floki.find("span.a-price-whole")
            |> Floki.text()
            |> String.trim()

          rating =
            item
            |> Floki.find("span.a-icon-alt")
            |> Floki.text()
            |> String.trim()
            |> clean_rating()

          reviews_count =
            item
            |> Floki.find("a[href*='#customerReviews'] span, a[href*='customerReviews'] span")
            |> Floki.text()
            |> String.trim()
            |> clean_reviews_count()

          link =
            item
            |> Floki.find("a.a-link-normal")
            |> Floki.attribute("href")
            |> Enum.find(fn href ->
              String.contains?(href, "/dp/") or String.contains?(href, "/sspa/click") or
                String.contains?(href, "/gp/")
            end)
            |> case do
              nil -> nil
              path -> "https://www.amazon.in" <> path
            end

          %{
            query: query,
            title: title,
            price: price,
            rating: rating,
            reviews_count: reviews_count,
            link: link
          }
        end)
        |> Enum.filter(fn product ->
          product.title != "" and not is_nil(product.link)
        end)

      _ ->
        []
    end
  end

  defp clean_rating(""), do: "N/A"

  defp clean_rating(str) do
    case String.split(str) do
      [val | _] -> val
      _ -> str
    end
  end

  defp clean_reviews_count(""), do: "0"

  defp clean_reviews_count(str) do
    str
    |> String.replace(["(", ")", ","], "")
    |> String.trim()
  end

  defp write_to_csv(products, path) do
    try do
      file = File.open!(path, [:write, :utf8])

      IO.write(file, to_csv_line(@csv_headers) <> "\n")

      Enum.each(products, fn p ->
        row = [
          p.query,
          p.title,
          p.price,
          p.rating,
          p.reviews_count,
          p.link
        ]

        IO.write(file, to_csv_line(row) <> "\n")
      end)

      File.close(file)
      :ok
    rescue
      e -> {:error, e}
    end
  end

  defp to_csv_line(fields) do
    fields
    |> Enum.map(&escape_csv_field/1)
    |> Enum.join(",")
  end

  defp escape_csv_field(nil), do: ""

  defp escape_csv_field(val) do
    val = to_string(val)

    if String.contains?(val, [",", "\"", "\n", "\r"]) do
      "\"" <> String.replace(val, "\"", "\"\"") <> "\""
    else
      val
    end
  end
end
