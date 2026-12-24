defmodule YouCongress.Accounts.UserNotifier do
  @moduledoc """
  The UserNotifier module.
  """

  import Swoosh.Email
  import Plug.HTML, only: [html_escape: 1]

  alias YouCongress.Mailer
  alias YouCongress.Accounts.User
  alias YouCongressWeb.Endpoint

  # Delivers the email using the application mailer.
  defp deliver(recipient, subject, text_body_content, html_body_content) do
    email =
      new()
      |> to(recipient)
      |> from({"YouCongress", "hello@youcongress.org"})
      |> subject(subject)
      |> text_body(text_body_content)
      |> html_body(html_body_content)

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  def deliver_sign_in_code(email, code) do
    title = Gettext.gettext(YouCongressWeb.Gettext, "Your YouCongress sign-in code")

    note =
      Gettext.gettext(
        YouCongressWeb.Gettext,
        "Enter this code in the original tab within 10 minutes. Never share it with anyone."
      )

    deliver(
      email,
      title,
      "#{title}: #{code}\n\n#{note}",
      build_html_email(title, [{:code, code}, note], nil, nil)
    )
  end

  def deliver_test do
    deliver(
      "hec@hecperez.com",
      "Test email",
      "Whatever",
      build_html_email("Test email", ["Whatever"], nil, nil)
    )
  end

  def deliver_newsletter_confirmation(email, confirmation_url) do
    deliver(
      email,
      "Confirm your YouCongress newsletter subscription",
      "Confirm your subscription by opening this link:\n\n#{confirmation_url}\n\nIf you did not request this, you can ignore this email.",
      build_html_email(
        "Confirm your subscription",
        ["Please confirm that you want to receive YouCongress news and product updates."],
        "Confirm subscription",
        confirmation_url
      )
    )
  end

  @doc """
  Notifies the YouCongress team when a new account is created.
  """
  def deliver_new_user_signup_notification(name, profile_url) do
    text_body = """
    A new user signed up for YouCongress.

    Name: #{name}
    Profile: #{profile_url}
    """

    html_body =
      build_html_email(
        "New user signup",
        ["A new user signed up for YouCongress.", "Name: #{name}"],
        "View profile",
        profile_url
      )

    deliver("hector@youcongress.org", "New YouCongress signup", text_body, html_body)
  end

  @doc """
  Notifies the YouCongress team when a Reconsider page is created.
  """
  def deliver_reconsideration_created_notification(creator_name, reconsideration_url) do
    text_body = """
    A new Reconsider page was created on YouCongress.

    Creator: #{creator_name}
    Page: #{reconsideration_url}
    """

    html_body =
      build_html_email(
        "New Reconsider page",
        ["A new Reconsider page was created on YouCongress.", "Creator: #{creator_name}"],
        "View Reconsider page",
        reconsideration_url
      )

    deliver("hector@youcongress.org", "New YouCongress Reconsider page", text_body, html_body)
  end

  defp build_html_email(title, paragraphs, button_label, button_url) do
    paragraph_markup =
      Enum.map_join(paragraphs, "\n", fn
        {:code, code} ->
          text = html_escape_text(code)

          "<p style=\"margin: 24px 0; text-align: center; font-size: 36px; font-weight: 700; letter-spacing: 0.25em; color: #0f172a;\">#{text}</p>"

        paragraph ->
          text = html_escape_text(paragraph)

          "<p style=\"margin: 0 0 16px; font-size: 15px; line-height: 1.6; color: #0f172a;\">#{text}</p>"
      end)

    button_markup =
      case {button_label, button_url} do
        {label, url} when is_binary(label) and is_binary(url) ->
          safe_label = html_escape_text(label)
          safe_url = html_escape_text(url)

          """
          <div style=\"text-align: center; margin: 32px 0;\">
            <a
              href=\"#{safe_url}\"
              style=\"display: inline-block; padding: 14px 28px; background-color: #0f172a; color: #ffffff; text-decoration: none; border-radius: 9999px; font-weight: 600; font-size: 15px;\"
            >#{safe_label}</a>
          </div>
          """

        _ ->
          ""
      end

    safe_title = html_escape_text(title)

    """
    <!DOCTYPE html>
    <html>
      <body style=\"margin: 0; padding: 24px; background-color: #f8fafc; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;\">
        <div style=\"max-width: 520px; margin: 0 auto; background-color: #ffffff; border: 1px solid #e2e8f0; border-radius: 16px; padding: 32px; box-shadow: 0 15px 45px rgba(15, 23, 42, 0.08);\">
          <p style=\"margin: 0 0 24px; font-size: 13px; letter-spacing: 0.08em; text-transform: uppercase; color: #94a3b8;\">YouCongress</p>
          <h1 style=\"margin: 0 0 24px; font-size: 22px; color: #0f172a;\">#{safe_title}</h1>
          #{paragraph_markup}
          #{button_markup}
          <p style=\"margin: 32px 0 0; font-size: 13px; color: #64748b;\">— The YouCongress Team</p>
        </div>
      </body>
    </html>
    """
  end

  defp html_escape_text(text) do
    text
    |> to_string()
    |> html_escape()
    |> IO.iodata_to_binary()
  end

  @doc """
  Deliver notification when quote finding process completes.
  """
  def deliver_quotes_found_notification(nil, _statement_title, _statement_slug, _num_quotes),
    do: {:ok, :no_email}

  def deliver_quotes_found_notification(email, statement_title, statement_slug, num_quotes) do
    statement_url = "#{Endpoint.url()}/p/#{statement_slug}"
    pluralized_quote = if num_quotes == 1, do: "quote", else: "quotes"

    text_body = """
    Hi,

    The quote search for \"#{statement_title}\" is complete.

    #{num_quotes} #{pluralized_quote} #{if num_quotes == 1, do: "was", else: "were"} added to the statement.

    Visit YouCongress to read them: #{statement_url}
    """

    html_body =
      build_html_email(
        "Quotes found for \"#{statement_title}\"",
        [
          "The quote search for \"#{statement_title}\" just wrapped up.",
          "#{num_quotes} #{pluralized_quote} #{if num_quotes == 1, do: "was", else: "were"} added to your statement."
        ],
        "Read the quotes",
        statement_url
      )

    deliver(email, "Quotes found for \"#{statement_title}\"", text_body, html_body)
  end

  @doc """
  Deliver instructions to confirm account.
  """
  def deliver_confirmation_instructions(%User{} = user, code) do
    text_body = """
    Hi #{user.email},

    Your six-digit YouCongress confirmation code is: #{code}

    Enter this code on the sign-up page within 24 hours to verify your email. If you didn't create an account with us, you can safely ignore this email.
    """

    html_body =
      build_html_email(
        "Confirm your email",
        [
          "Thanks for signing up for YouCongress.",
          "Enter the six-digit code below on the sign-up screen within 24 hours to confirm your email address.",
          {:code, code}
        ],
        nil,
        nil
      )

    deliver(user.email, "Confirmation instructions", text_body, html_body)
  end

  @doc """
  Deliver a one-time magic link for signing in.
  """
  def deliver_magic_login_instructions(%User{} = user, url) do
    text_body = """
    Hi #{user.email},

    Sign in to YouCongress by visiting the link below:

    #{url}

    This link expires in 15 minutes and can only be used once. If you didn't request it, you can safely ignore this email.
    """

    html_body =
      build_html_email(
        "Sign in to YouCongress",
        [
          "We received a request to sign in to #{user.email}.",
          "Use the button below within 15 minutes. The link can only be used once."
        ],
        "Sign in to YouCongress",
        url
      )

    deliver(user.email, "Your YouCongress sign-in link", text_body, html_body)
  end

  @doc """
  Deliver a one-time link that confirms a new user's email and signs them in.
  """
  def deliver_registration_magic_link_instructions(%User{} = user, url, opts \\ []) do
    results_url = opts[:results_url]

    text_body = """
    Hi #{user.email},

    #{registration_text_intro(results_url)}

    #{url}

    This link expires in 15 minutes and can only be used once. If you didn't create an account, you can safely ignore this email.
    """

    html_body =
      build_html_email(
        "Confirm your email",
        registration_paragraphs(user, results_url),
        if(results_url, do: "Confirm email and see results", else: "Confirm your email"),
        url
      )

    deliver(user.email, "Confirm your YouCongress email", text_body, html_body)
  end

  defp registration_text_intro(nil) do
    "Confirm your email and sign in to YouCongress by visiting the link below:"
  end

  defp registration_text_intro(results_url) do
    "Confirm your email and see results from #{results_url} by visiting the link below:"
  end

  defp registration_paragraphs(user, nil) do
    [
      "Thanks for signing up for YouCongress.",
      "Use the button below within 15 minutes to confirm #{user.email} and sign in. The link can only be used once."
    ]
  end

  defp registration_paragraphs(user, results_url) do
    [
      "Thanks for sharing your response on YouCongress.",
      "Confirm #{user.email} to record your response and see results from #{results_url}.",
      "Use the button below within 15 minutes. The link can only be used once."
    ]
  end

  @doc """
  Deliver instructions to reset a user password.
  """
  def deliver_reset_password_instructions(user, url) do
    text_body = """
    Hi #{user.email},

    You can set a new password by visiting the link below:

    #{url}

    If you didn't request this change, please ignore this.
    """

    html_body =
      build_html_email(
        "Set a new password",
        [
          "We received a request to set a new password for #{user.email}.",
          "Click the button below to create a new password. This link expires shortly for your security."
        ],
        "Set password",
        url
      )

    deliver(user.email, "Set your YouCongress password", text_body, html_body)
  end

  @doc """
  Deliver instructions to update a user email.
  """
  def deliver_update_email_instructions(user, url) do
    text_body = """
    Hi #{user.email},

    You can update your email address by visiting the link below:

    #{url}

    If you didn't request this change, please ignore this.
    """

    html_body =
      build_html_email(
        "Update your email",
        [
          "You recently told us you'd like to use a different email address for YouCongress.",
          "Hit the button below to confirm that change."
        ],
        "Update email",
        url
      )

    deliver(user.email, "Update email instructions", text_body, html_body)
  end
end
