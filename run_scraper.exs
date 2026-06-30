queries = ["nvme ssd", "sata hardrive"]
output_file = "amazon_products.csv"

IO.puts("=== Amazon Scraper Run ===")
IO.puts("Queries: #{inspect(queries)}")
IO.puts("Output file: #{output_file}\n")

case EcommerceScrapper.scrape(queries, output_file) do
  {:ok, products} ->
    IO.puts("\n=== Scrape Completed Successfully ===")
    IO.puts("Total products retrieved: #{length(products)}")

    IO.puts("\nSample data retrieved (first 3 items):")
    products
    |> Enum.take(3)
    |> Enum.with_index(1)
    |> Enum.each(fn {p, idx} ->
      IO.puts("  #{idx}. [#{p.query}] #{String.slice(p.title, 0, 60)}... - Price: INR #{p.price} | Rating: #{p.rating} | Reviews: #{p.reviews_count}")
    end)

    if File.exists?(output_file) do
      {:ok, %File.Stat{size: size}} = File.stat(output_file)
      IO.puts("\nCSV file created successfully at '#{output_file}' (Size: #{size} bytes)")
    else
      IO.puts("\nWarning: CSV file was not found at '#{output_file}'")
    end

  {:error, reason} ->
    IO.puts("\nScrape failed: #{inspect(reason)}")
end
